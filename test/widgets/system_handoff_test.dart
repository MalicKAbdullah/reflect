import 'dart:async';
import 'dart:io';

import 'package:core_backup/core_backup.dart';
import 'package:core_crypto/core_crypto.dart';
import 'package:core_theme/core_theme.dart';
import 'package:core_update/core_update.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:reflect/src/app.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/interfaces/documents.dart';
import 'package:reflect/src/core/interfaces/file_cipher.dart';
import 'package:reflect/src/core/interfaces/system_pickers.dart';
import 'package:reflect/src/core/router/app_router.dart';
import 'package:reflect/src/core/security/handoff_backup_folder.dart';
import 'package:reflect/src/core/security/handoff_cache.dart';
import 'package:reflect/src/features/attachments/widgets/entry_file_row.dart';
import 'package:reflect/src/features/attachments/widgets/photo_thumbnail.dart';
import 'package:reflect/src/features/auth/providers/auth_providers.dart';
import 'package:reflect/src/features/entries/models/journal_entry.dart';
import 'package:reflect/src/features/entries/providers/entries_providers.dart';
import 'package:reflect/src/features/entries/services/drafts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes/fakes.dart';

/// Android pauses the app while a system screen it opened is in front.
void _leave(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void _comeBack(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

/// The photo picker and the backup file picker, as Android runs them: the app
/// goes behind, and the file arrives just before it is back in front.
final class _Picker implements IPhotoPicker, IBackupFilePicker {
  _Picker(this.tester, {this.stopsApp = false});

  final WidgetTester tester;

  /// Whether Android stops the app behind the picker, which then never
  /// answers the call that opened it.
  final bool stopsApp;

  String? file;
  void Function() whileAway = () {};
  bool _interrupted = false;

  Future<String?> _open() async {
    _leave(tester);
    if (stopsApp) {
      _interrupted = true;
      return Completer<String?>().future;
    }
    whileAway();
    scheduleMicrotask(() => _comeBack(tester));
    return file;
  }

  @override
  Future<String?> pick([ImageSource? source]) => _open();

  @override
  Future<String?> takeInterrupted() async {
    if (!_interrupted) return null;
    _interrupted = false;
    return file;
  }
}

/// The same for the picker of any files.
final class _Documents extends FakeDocuments {
  _Documents(this.tester, {required this.stopsApp});

  final WidgetTester tester;
  final bool stopsApp;
  void Function() whileAway = () {};

  @override
  Future<List<PickedDocument>> pick() async {
    _leave(tester);
    if (stopsApp) {
      interrupted = picked;
      return Completer<List<PickedDocument>>().future;
    }
    whileAway();
    scheduleMicrotask(() => _comeBack(tester));
    return picked;
  }
}

/// Holds back the encryption of a large file until the test lets it go on.
final class _SlowCipher implements IFileCipher {
  Completer<void>? hold;

  @override
  Future<int> seal({
    required Uri from,
    required File to,
    required Uint8List key,
  }) async {
    await hold?.future;
    return const DartFileCipher().seal(from: from, to: to, key: key);
  }

  @override
  Future<void> unseal({
    required File from,
    required Uri? to,
    required Uint8List key,
  }) =>
      const DartFileCipher().unseal(from: from, to: to, key: key);
}

final class _LeavingFolder implements IBackupFolder {
  _LeavingFolder(this.tester);

  final WidgetTester tester;

  @override
  Future<BackupFolderSelection?> pickFolder() async {
    _leave(tester);
    _comeBack(tester);
    return const BackupFolderSelection(uri: 'content://x', name: 'x');
  }

  @override
  Future<void> writeFile({
    required String folderUri,
    required String fileName,
    required Uint8List bytes,
  }) async {}
}

final class _NoUpdates implements IUpdateService {
  @override
  Future<UpdateCheck> check() async => const UpToDate();

  @override
  Future<bool> openDownload(UpdateInfo info) async => false;
}

void main() {
  late Directory dir;
  late Directory cache;
  late ProviderContainer container;
  late FakeAttachmentStore photos;
  late InMemoryFileStore draftFile;
  late _Picker photoPicker;
  late _Picker backupPicker;
  late _Documents documents;
  late _SlowCipher fileCipher;
  late FakeSecureStorage storage;
  late InMemoryFileStore journal;
  late FixedClock clock;

  setUp(() {
    clock = FixedClock(DateTime(2026, 7, 3, 12));
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Reflect',
      packageName: 'reflect',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    dir = Directory.systemTemp.createTempSync('reflect_handoff');
    cache = Directory('${dir.path}/cache')..createSync();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async =>
          call.method == 'getTemporaryDirectory' ? cache.path : dir.path,
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Lets real I/O and isolates finish, then draws.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Starts the app on whatever the stores hold.
  Future<void> start(WidgetTester tester) async {
    final appearance = await AppearanceController.load();
    container = ProviderContainer(
      overrides: [
        secureStorageProvider.overrideWithValue(storage),
        fileStoreProvider.overrideWithValue(journal),
        attachmentStoreProvider.overrideWithValue(photos),
        draftsProvider.overrideWithValue(
          Drafts(fileStore: draftFile, cipher: const CipherService()),
        ),
        photoPickerProvider.overrideWithValue(photoPicker),
        backupFilePickerProvider.overrideWithValue(backupPicker),
        documentsProvider.overrideWithValue(documents),
        fileCipherProvider.overrideWithValue(fileCipher),
        keyDerivationProvider.overrideWithValue(FakeKeyDerivation()),
        biometricAuthProvider
            .overrideWithValue(FakeBiometricAuth(available: false)),
        clockProvider.overrideWithValue(clock),
        reminderSchedulerProvider.overrideWithValue(FakeReminderScheduler()),
        backupFolderProvider.overrideWithValue(
          HandoffBackupFolder(
            _LeavingFolder(tester),
            cache: HandoffCache(() async => cache),
            copy: (_, {required folderUri, required name}) async {},
          ),
        ),
        appearanceProvider.overrideWithValue(appearance),
        updateServiceProvider.overrideWithValue(_NoUpdates()),
        starPromptProvider.overrideWith((_) => fakeStarPrompt()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        key: ObjectKey(container),
        container: container,
        child: const ReflectApp(),
      ),
    );
    await settle(tester);
  }

  Future<void> open(
    WidgetTester tester,
    String route, {
    bool stopsApp = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(500, 1400);
    addTearDown(tester.view.reset);
    photos = FakeAttachmentStore();
    draftFile = InMemoryFileStore();
    storage = FakeSecureStorage();
    journal = InMemoryFileStore();
    photoPicker = _Picker(tester, stopsApp: stopsApp);
    backupPicker = _Picker(tester, stopsApp: stopsApp);
    documents = _Documents(tester, stopsApp: stopsApp);
    fileCipher = _SlowCipher();
    await start(tester);
    final session = container.read(sessionProvider.notifier);
    session.setup('123456').ignore();
    await settle(tester);
    session.finishRecoveryOffer().ignore();
    await settle(tester);
    container.read(appRouterProvider).go(route);
    await settle(tester);
  }

  Future<void> unlock(WidgetTester tester) async {
    container.read(sessionProvider.notifier).unlock('123456').ignore();
    await settle(tester);
    expect(container.read(sessionProvider), AuthStatus.unlocked);
  }

  /// Android stopped the app; the user opens it again and unlocks.
  Future<void> startAgainAndUnlock(WidgetTester tester) async {
    // A stopped app does not get to close its editor.
    draftFile = InMemoryFileStore()..bytes = draftFile.bytes;
    await tester.pumpWidget(const SizedBox());
    _comeBack(tester);
    await start(tester);
    expect(container.read(sessionProvider), AuthStatus.locked);
    await unlock(tester);
  }

  File photoFile() => File('${dir.path}/p.jpg')
    ..writeAsBytesSync(img.encodeJpg(img.Image(width: 40, height: 30)));

  Future<File> backupFile(WidgetTester tester) async {
    final at = DateTime(2026, 7, 3);
    final file = File('${dir.path}/b.rfbackup');
    await tester.runAsync(
      () => container.read(backupServiceProvider).export(
        entries: [
          JournalEntry(
            id: 'a',
            title: 'Kept',
            body: 'From the old phone',
            mood: 4,
            tags: const [],
            createdAt: at,
            updatedAt: at,
          ),
        ],
        passphrase: 'long passphrase',
        dataKey: container.read(sessionProvider.notifier).dataKey,
        to: file,
      ),
    );
    return file;
  }

  Future<void> addPhoto(WidgetTester tester, String source) async {
    await tester.enterText(find.byType(TextField).last, 'Half a thought');
    await tester.tap(find.byIcon(Icons.add_photo_alternate_outlined));
    await settle(tester);
    await tester.tap(find.text(source));
    await settle(tester);
  }

  List<PickedDocument> twoFiles() => [
        for (final name in ['رسالة قديمة.pdf', 'Garden plan 1998.pdf'])
          PickedDocument(
            uri: (File('${dir.path}/$name')..writeAsStringSync(name)).uri,
            name: name,
            type: 'application/pdf',
          ),
      ];

  List<FileSystemEntity> filesOnDisk() {
    final folder = Directory('${dir.path}/files');
    return folder.existsSync() ? folder.listSync() : const [];
  }

  Future<void> addFiles(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField).last, 'Half a thought');
    await tester.tap(find.text('Add files'));
    await settle(tester);
  }

  void expectEditorWithFiles() {
    expect(container.read(sessionProvider), AuthStatus.unlocked);
    expect(find.text('New entry'), findsOneWidget);
    expect(find.text('Half a thought'), findsOneWidget);
    expect(find.text('رسالة قديمة.pdf'), findsOneWidget);
    expect(find.text('Garden plan 1998.pdf'), findsOneWidget);
    expect(find.byType(EntryFileRow), findsNWidgets(2));
    expect(filesOnDisk(), hasLength(2));
  }

  Future<void> finishRestoring(WidgetTester tester) async {
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'long passphrase',
    );
    await tester.tap(find.text('Open'));
    await settle(tester);
    await tester.tap(find.text('Merge'));
    await settle(tester);
    final entries = container.read(entriesProvider).requireValue;
    expect(entries.single.title, 'Kept');
  }

  void expectEditorWithPhoto() {
    expect(container.read(sessionProvider), AuthStatus.unlocked);
    expect(find.text('New entry'), findsOneWidget);
    expect(find.text('Half a thought'), findsOneWidget);
    expect(find.byType(PhotoThumbnail), findsOneWidget);
    expect(photos.files, hasLength(1));
  }

  for (final source in ['Choose from gallery', 'Take a photo']) {
    testWidgets('$source adds the photo', (tester) async {
      await open(tester, AppRoutes.newEntry);
      final photo = photoFile();
      photoPicker.file = photo.path;
      await addPhoto(tester, source);
      expectEditorWithPhoto();
      expect(photo.existsSync(), isFalse, reason: 'the copy is not encrypted');
    });
  }

  testWidgets('a photo picked past the auto-lock time waits for the unlock',
      (tester) async {
    await open(tester, AppRoutes.newEntry);
    photoPicker
      ..file = photoFile().path
      ..whileAway = () => clock.advance(const Duration(minutes: 2));
    await addPhoto(tester, 'Choose from gallery');
    expect(container.read(sessionProvider), AuthStatus.locked);
    expect(photos.files, isEmpty);
    await unlock(tester);
    expectEditorWithPhoto();
  });

  testWidgets('picked files are added, removed and saved with the entry',
      (tester) async {
    await open(tester, AppRoutes.newEntry);
    documents.picked = twoFiles();
    await addFiles(tester);
    expectEditorWithFiles();

    await tester.tap(find.byTooltip('Remove file').first);
    await settle(tester);
    expect(find.byType(EntryFileRow), findsOneWidget);
    expect(filesOnDisk(), hasLength(1));

    container.read(appRouterProvider).go(AppRoutes.timeline);
    await settle(tester);
    container.read(appRouterProvider).push<void>(AppRoutes.newEntry).ignore();
    await settle(tester);
    expect(find.text('Garden plan 1998.pdf'), findsOneWidget);
    await tester.tap(find.byTooltip('Save'));
    await settle(tester);
    final entry = container.read(entriesProvider).requireValue.single;
    expect(entry.files.single.name, 'Garden plan 1998.pdf');

    container.read(appRouterProvider).push<void>('/entry/${entry.id}').ignore();
    await settle(tester);
    String? opened;
    documents.onHandedOver =
        (copy, name, _) async => opened = '$name: ${copy.readAsStringSync()}';
    await tester.tap(find.byType(EntryFileRow));
    await settle(tester);
    expect(opened, 'Garden plan 1998.pdf: Garden plan 1998.pdf');
    expect(cache.listSync(), isEmpty);

    filesOnDisk().single.deleteSync();
    await tester.tap(find.byType(EntryFileRow));
    await settle(tester);
    expect(find.text('This file is missing or damaged'), findsOneWidget);
  });

  testWidgets('files picked past the auto-lock time wait for the unlock',
      (tester) async {
    await open(tester, AppRoutes.newEntry);
    documents
      ..picked = twoFiles()
      ..whileAway = () => clock.advance(const Duration(minutes: 2));
    await addFiles(tester);
    expect(container.read(sessionProvider), AuthStatus.locked);
    expect(filesOnDisk(), isEmpty);
    await unlock(tester);
    expectEditorWithFiles();
  });

  testWidgets('a lock while files are being added loses none of them',
      (tester) async {
    await open(tester, AppRoutes.newEntry);
    documents.picked = twoFiles();
    final hold = fileCipher.hold = Completer<void>();
    await addFiles(tester);
    expect(find.text('Adding'), findsOneWidget);
    // Saving now would leave the files out.
    await tester.tap(find.byTooltip('Save'));
    await settle(tester);
    expect(container.read(entriesProvider).requireValue, isEmpty);

    _leave(tester);
    await tester.pump();
    _comeBack(tester);
    await settle(tester);
    expect(container.read(sessionProvider), AuthStatus.locked);
    fileCipher.hold = null;
    hold.complete();
    await settle(tester);
    expect(filesOnDisk(), isEmpty);
    // The picker of Android leaves the files where they are; this one copies.
    documents.picked = twoFiles();
    await unlock(tester);
    expectEditorWithFiles();
  });

  testWidgets('the idle lock waits for a file that is being added',
      (tester) async {
    await open(tester, AppRoutes.newEntry);
    documents.picked = twoFiles();
    final hold = fileCipher.hold = Completer<void>();
    await addFiles(tester);
    await tester.pump(const Duration(minutes: 10));
    expect(container.read(sessionProvider), AuthStatus.unlocked);
    fileCipher.hold = null;
    hold.complete();
    await settle(tester);
    expectEditorWithFiles();
    await tester.pump(const Duration(minutes: 10));
    expect(container.read(sessionProvider), AuthStatus.locked);
  });

  testWidgets('a chosen date and time survive a lock and are saved',
      (tester) async {
    await open(tester, AppRoutes.newEntry);
    expect(find.text('Fri, Jul 3, 2026'), findsOneWidget);
    expect(find.text('Now'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Half a thought');
    await tester.tap(find.text('Fri, Jul 3, 2026'));
    await settle(tester);
    // Tomorrow cannot be chosen.
    await tester.tap(find.text('4'));
    await tester.tap(find.text('2'));
    await tester.tap(find.text('OK'));
    await settle(tester);
    expect(find.text('Thu, Jul 2, 2026'), findsOneWidget);
    await tester
        .tap(find.text(DateFormat.jm().format(DateTime(2026, 7, 2, 12))));
    await settle(tester);
    await tester.tap(find.text('AM'));
    await tester.tap(find.text('OK'));
    await settle(tester);
    expect(find.text(DateFormat.jm().format(DateTime(2026, 7, 2))),
        findsOneWidget);

    container.read(sessionProvider.notifier).lock();
    await settle(tester);
    await unlock(tester);
    expect(find.text('Thu, Jul 2, 2026'), findsOneWidget);
    await tester.tap(find.byTooltip('Save'));
    await settle(tester);
    final entry = container.read(entriesProvider).requireValue.single;
    expect(entry.createdAt, DateTime(2026, 7, 2));
    expect(entry.updatedAt, clock.current);

    // Changing only the date of a saved entry is an unsaved change.
    final edit = AppRoutes.editEntry(entry.id);
    container.read(appRouterProvider).push<void>(edit).ignore();
    await settle(tester);
    await tester.tap(find.text('Thu, Jul 2, 2026'));
    await settle(tester);
    await tester.tap(find.text('1'));
    await tester.tap(find.text('OK'));
    await settle(tester);
    expect(container.read(draftsProvider)[entry.id]!.date, DateTime(2026, 7));
    expect(find.text('Draft saved'), findsOneWidget);
    await tester.tap(find.byTooltip('Save'));
    await settle(tester);
    expect(
      container.read(entriesProvider).requireValue.single.createdAt,
      DateTime(2026, 7),
    );
    expect(container.read(draftsProvider)[entry.id], isNull);
  });

  testWidgets('cancelling the picker keeps the text', (tester) async {
    await open(tester, AppRoutes.newEntry);
    await addPhoto(tester, 'Choose from gallery');
    expect(find.text('Half a thought'), findsOneWidget);
    expect(find.byType(PhotoThumbnail), findsNothing);
  });

  testWidgets('a backup picked for restoring is restored', (tester) async {
    await open(tester, AppRoutes.backup);
    backupPicker.file = (await backupFile(tester)).path;
    await tester.tap(find.text('Import backup file'));
    await settle(tester);
    await finishRestoring(tester);
  });

  testWidgets('choosing a backup folder keeps the session', (tester) async {
    await open(tester, AppRoutes.settings);
    await container.read(backupFolderProvider).pickFolder();
    await settle(tester);
    expect(container.read(sessionProvider), AuthStatus.unlocked);
  });

  testWidgets('leaving the app locks, and the unsaved text comes back',
      (tester) async {
    await open(tester, AppRoutes.newEntry);
    await tester.enterText(find.byType(TextField).last, 'Half a thought');
    _leave(tester);
    await tester.pump();
    expect(container.read(sessionProvider), AuthStatus.locked);
    _comeBack(tester);
    await settle(tester);
    expect(find.text('Half a thought'), findsNothing);
    await unlock(tester);
    expect(find.text('New entry'), findsOneWidget);
    expect(find.text('Half a thought'), findsOneWidget);
  });

  testWidgets('text left behind in the editor is there after a lock',
      (tester) async {
    await open(tester, AppRoutes.timeline);
    container.read(appRouterProvider).push<void>(AppRoutes.newEntry).ignore();
    await settle(tester);
    await tester.enterText(find.byType(TextField).last, 'Half a thought');
    container.read(appRouterProvider).pop();
    await settle(tester);
    container.read(sessionProvider.notifier).lock();
    await settle(tester);
    await unlock(tester);
    expect(find.text('New entry'), findsNothing, reason: 'it was closed');
    container.read(appRouterProvider).push<void>(AppRoutes.newEntry).ignore();
    await settle(tester);
    expect(find.text('Half a thought'), findsOneWidget);
  });

  testWidgets('an unlock removes unencrypted copies left in the cache',
      (tester) async {
    await open(tester, AppRoutes.timeline);
    container.read(sessionProvider.notifier).lock();
    await settle(tester);
    File('${cache.path}/1084b367/20.jpg').createSync(recursive: true);
    File('${cache.path}/share_plus/reflect-yearbook-2026.pdf')
        .createSync(recursive: true);
    File('${cache.path}/reflect-yearbook-2026.pdf').createSync();
    await unlock(tester);
    expect(cache.listSync(), isEmpty);
  });

  // Last, because the call Android cut off never ends in this process, where
  // in a real one it is gone.
  testWidgets('a photo and the text survive Android stopping the app',
      (tester) async {
    await open(tester, AppRoutes.newEntry, stopsApp: true);
    photoPicker.file = photoFile().path;
    await addPhoto(tester, 'Choose from gallery');
    expect(
      String.fromCharCodes(draftFile.bytes!),
      isNot(contains('Half a thought')),
    );
    await startAgainAndUnlock(tester);
    expectEditorWithPhoto();
  });

  testWidgets('files and the text survive Android stopping the app',
      (tester) async {
    await open(tester, AppRoutes.newEntry, stopsApp: true);
    documents.picked = twoFiles();
    await addFiles(tester);
    await startAgainAndUnlock(tester);
    expectEditorWithFiles();
  });

  testWidgets('a restore goes on after Android stopped the app',
      (tester) async {
    await open(tester, AppRoutes.backup, stopsApp: true);
    backupPicker.file = (await backupFile(tester)).path;
    await tester.tap(find.text('Import backup file'));
    await settle(tester);
    await startAgainAndUnlock(tester);
    await finishRestoring(tester);
  });
}
