import 'dart:io';

import 'package:core_backup/core_backup.dart';
import 'package:core_crypto/core_crypto.dart';
import 'package:core_star/core_star.dart';
import 'package:core_storage/core_storage.dart';
import 'package:core_theme/core_theme.dart';
import 'package:core_update/core_update.dart';
import 'package:reflect/src/core/store_build.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:reflect/src/core/app_info.dart';
import 'package:reflect/src/core/clock.dart';
import 'package:reflect/src/core/interfaces/attachment_store.dart';
import 'package:reflect/src/core/interfaces/biometric_auth.dart';
import 'package:reflect/src/core/interfaces/documents.dart';
import 'package:reflect/src/core/interfaces/file_cipher.dart';
import 'package:reflect/src/core/interfaces/journal_file_store.dart';
import 'package:reflect/src/core/interfaces/key_derivation.dart';
import 'package:reflect/src/core/interfaces/reminder_scheduler.dart';
import 'package:reflect/src/core/interfaces/system_pickers.dart';
import 'package:reflect/src/core/security/file_sharer.dart';
import 'package:reflect/src/core/security/foreground_work.dart';
import 'package:reflect/src/core/security/handoff_backup_folder.dart';
import 'package:reflect/src/core/security/handoff_cache.dart';
import 'package:reflect/src/core/storage_keys.dart';
import 'package:reflect/src/features/attachments/data/entry_file_store.dart';
import 'package:reflect/src/features/attachments/services/attachment_service.dart';
import 'package:reflect/src/features/attachments/services/entry_files.dart';
import 'package:reflect/src/features/auth/providers/auth_providers.dart';
import 'package:reflect/src/features/auth/services/biometric_unlock_service.dart';
import 'package:reflect/src/features/auth/services/pin_auth_service.dart';
import 'package:reflect/src/features/backup/services/backup_service.dart';
import 'package:reflect/src/features/entries/data/journal_repository.dart';
import 'package:reflect/src/features/entries/providers/entries_providers.dart';
import 'package:reflect/src/features/entries/services/drafts.dart';

/// Composition root. Tests override the leaf providers (storage, file store,
/// key derivation, clock) with in-memory fakes — no platform channels.
final clockProvider = Provider<Clock>((_) => const SystemClock());

final secureStorageProvider = Provider<ISecureStorage>(
  (_) => const SecureStorageImpl(FlutterSecureStorage()),
);

final fileStoreProvider = Provider<IJournalFileStore>(
  (_) => const DocumentsJournalFileStore('reflect_journal.enc'),
);

final cipherServiceProvider = Provider<CipherService>(
  (_) => const CipherService(),
);

final keyDerivationProvider = Provider<IKeyDerivation>(
  (_) => const Argon2KeyDerivation(KeyDerivationService()),
);

final pinAuthServiceProvider = Provider<PinAuthService>(
  (ref) => PinAuthService(
    storage: ref.watch(secureStorageProvider),
    keyDerivation: ref.watch(keyDerivationProvider),
    cipher: ref.watch(cipherServiceProvider),
    fileStore: ref.watch(fileStoreProvider),
    clock: ref.watch(clockProvider),
  ),
);

final journalRepositoryProvider = Provider<JournalRepository>(
  (ref) => JournalRepository(
    fileStore: ref.watch(fileStoreProvider),
    cipher: ref.watch(cipherServiceProvider),
  ),
);

final biometricAuthProvider = Provider<IBiometricAuth>(
  (_) => LocalAuthBiometric(),
);

final biometricUnlockServiceProvider = Provider<BiometricUnlockService>(
  (ref) => BiometricUnlockService(
    storage: ref.watch(secureStorageProvider),
    biometric: ref.watch(biometricAuthProvider),
    pinAuth: ref.watch(pinAuthServiceProvider),
  ),
);

final backupServiceProvider = Provider<BackupService>(
  (ref) => BackupService(
    keyDerivation: ref.watch(keyDerivationProvider),
    cipher: ref.watch(cipherServiceProvider),
    photos: ref.watch(attachmentStoreProvider),
    files: ref.watch(entryFilesProvider),
    appVersion: () => ref.read(appVersionProvider.future),
    clock: ref.watch(clockProvider),
  ),
);

final draftsProvider = Provider<Drafts>(
  (ref) => Drafts(
    fileStore: const DocumentsJournalFileStore('reflect_drafts.enc'),
    cipher: ref.watch(cipherServiceProvider),
  ),
);

final handoffCacheProvider = Provider<HandoffCache>(
  (_) => HandoffCache(getTemporaryDirectory),
);

final fileSharerProvider = Provider<FileSharer>(
  (ref) => FileSharer(
    cache: ref.watch(handoffCacheProvider),
    documents: ref.watch(documentsProvider),
  ),
);

final documentsProvider = Provider<IDocuments>(
  (_) =>
      Platform.isAndroid ? const AndroidDocuments() : const PluginDocuments(),
);

final fileCipherProvider = Provider<IFileCipher>(
  (_) =>
      Platform.isAndroid ? const AndroidFileCipher() : const DartFileCipher(),
);

final foregroundWorkProvider = Provider<ForegroundWork>(
  (_) => ForegroundWork(
    keepScreenOn: Platform.isAndroid ? androidKeepScreenOn : (_) {},
  ),
);

final photoPickerProvider = Provider<IPhotoPicker>((_) => SystemPhotoPicker());

final backupFilePickerProvider = Provider<IBackupFilePicker>(
  (_) => Platform.isAndroid
      ? const AndroidBackupFilePicker()
      : const PluginBackupFilePicker(),
);

/// Backup destination folder (shared engine). Android uses the Storage Access
/// Framework so a Google Drive folder can be picked; iOS uses app documents.
final backupFolderProvider = Provider<IBackupFolder>(
  (ref) => Platform.isAndroid
      ? HandoffBackupFolder(
          SafBackupFolder(),
          cache: ref.watch(handoffCacheProvider),
          copy: copyIntoSafFolder,
        )
      : HandoffBackupFolder(
          const AppDocumentsBackupFolder(),
          cache: ref.watch(handoffCacheProvider),
          copy: copyIntoAppDocuments,
        ),
);

/// Scheduled auto-backup engine (shared core_backup), namespaced to Reflect.
final autoBackupServiceProvider = Provider<AutoBackupService>(
  (ref) => AutoBackupService(
    storage: ref.watch(secureStorageProvider),
    folder: ref.watch(backupFolderProvider),
    keyPrefix: 'reflect',
    fileLabel: 'Reflect',
    fileExtension: BackupService.fileExtension,
    now: () => ref.read(clockProvider).now(),
  ),
);

/// Writes the encrypted `.rfbackup` of the current journal for the
/// [HandoffBackupFolder]. Requires an unlocked session for the data key.
final reflectBackupProducerProvider = Provider<BackupProducer>((ref) {
  return (passphrase) async {
    final cache = ref.read(handoffCacheProvider);
    final folder = await cache.borrow();
    try {
      ref.read(unreadableInBackupProvider.notifier).state = 0;
      final backup = File('${folder.path}${Platform.pathSeparator}backup');
      final unreadable = await ref.read(backupServiceProvider).export(
            entries: await ref.read(entriesProvider.future),
            passphrase: passphrase!,
            dataKey: ref.read(sessionProvider.notifier).dataKey,
            to: backup,
          );
      ref.read(unreadableInBackupProvider.notifier).state = unreadable;
      return HandoffBackupFolder.reference(backup);
    } catch (_) {
      await cache.giveBack(folder);
      rethrow;
    }
  };
});

/// How many photos and files the last automatic backup had to leave out.
final unreadableInBackupProvider = StateProvider<int>((_) => 0);

final attachmentStoreProvider = Provider<IAttachmentStore>(
  (_) => const DocumentsAttachmentStore(),
);

/// Encrypted photo attachments. The session notifier clears its plaintext
/// cache on every lock.
final attachmentServiceProvider = Provider<AttachmentService>(
  (ref) => AttachmentService(
    store: ref.watch(attachmentStoreProvider),
    cipher: ref.watch(cipherServiceProvider),
  ),
);

final entryFileStoreProvider = Provider<EntryFileStore>(
  (_) => EntryFileStore(() async {
    final documents = await getApplicationDocumentsDirectory();
    return Directory('${documents.path}${Platform.pathSeparator}files');
  }),
);

/// Encrypted files of any type attached to entries.
final entryFilesProvider = Provider<EntryFiles>(
  (ref) => EntryFiles(
    store: ref.watch(entryFileStoreProvider),
    cipher: ref.watch(fileCipherProvider),
    documents: ref.watch(documentsProvider),
    cache: ref.watch(handoffCacheProvider),
    sharer: ref.watch(fileSharerProvider),
    work: ref.watch(foregroundWorkProvider),
  ),
);

/// Daily reminder scheduling. A no-op by default (tests, unsupported
/// platforms); main() overrides it with the notification-plugin
/// implementation.
final reminderSchedulerProvider = Provider<IReminderScheduler>(
  (_) => const NoopReminderScheduler(),
);

/// The System / Light / Dark choice. It is loaded before `runApp` so the
/// first frame (the lock screen included) has the right theme, so there is
/// no default: main() and every test that builds the app or Settings
/// override it with a loaded controller.
final appearanceProvider = Provider<AppearanceController>(
  (_) => throw UnimplementedError('appearanceProvider is set in main()'),
);

// -- In-app update (core_update) ------------------------------------------

/// Secure-storage key for the auto-check preference.
const String updateAutoCheckKey = ReflectKeys.updateAutoCheck;

final updateServiceProvider = Provider<IUpdateService>(
  (_) => GithubUpdateService(owner: AppInfo.owner, repo: AppInfo.repo),
);

/// Auto-check preference (persisted; on by default). Toggle in Settings.
final updateAutoCheckProvider = FutureProvider<bool>(
  (ref) async =>
      await ref.watch(secureStorageProvider).read(key: updateAutoCheckKey) !=
      'false',
);

/// The pending update; null when the check is off or found no new release.
/// A failed automatic check stays silent: only "Check now" reports why.
final updateCheckProvider = FutureProvider<UpdateInfo?>((ref) async {
  if (kStoreBuild) return null;
  if (!await ref.watch(updateAutoCheckProvider.future)) return null;
  return switch (await ref.watch(updateServiceProvider).check()) {
    UpdateAvailable(:final info) => info,
    UpToDate() || UpdateCheckFailed() => null,
  };
});

/// Session-only dismissal of the update banner.
final updateDismissedProvider = StateProvider<bool>((_) => false);

/// The quiet request for a GitHub star (core_star).
final starPromptProvider = Provider<StarPrompt>((ref) {
  final prompt = StarPrompt(
    const StarProject(
      appName: AppInfo.name,
      owner: AppInfo.owner,
      repo: AppInfo.repo,
    ),
  );
  ref.onDispose(prompt.dispose);
  return prompt;
});
