import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:core_crypto/core_crypto.dart';
import 'package:core_theme/core_theme.dart';
import 'package:core_update/core_update.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:reflect/src/app.dart';
import 'package:reflect/src/core/app_info.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/interfaces/system_pickers.dart';
import 'package:reflect/src/core/router/app_router.dart';
import 'package:reflect/src/core/security/handoff_cache.dart';
import 'package:reflect/src/features/attachments/data/entry_file_store.dart';
import 'package:reflect/src/features/attachments/services/photo_cipher.dart';
import 'package:reflect/src/features/auth/providers/auth_providers.dart';
import 'package:reflect/src/features/entries/models/journal_entry.dart';
import 'package:reflect/src/features/entries/providers/entries_providers.dart';
import 'package:reflect/src/features/entries/services/drafts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes/fakes.dart';

const testPin = '123456';

/// Today, for every test on the harness.
final testNow = DateTime(2026, 7, 3, 12);

JournalEntry entry(
  String id, {
  String title = '',
  String body = 'A quiet day',
  int mood = 3,
  List<String> tags = const [],
  List<String> photoIds = const [],
  DateTime? at,
}) =>
    JournalEntry(
      id: id,
      title: title,
      body: body,
      mood: mood,
      tags: tags,
      photoIds: photoIds,
      createdAt: at ?? testNow,
      updatedAt: at ?? testNow,
    );

/// A backup file picker that answers with [file].
final class FakeBackupPicker implements IBackupFilePicker {
  String? file;

  @override
  Future<String?> pick([ImageSource? source]) async => file;

  @override
  Future<String?> takeInterrupted() async => null;
}

/// A photo picker that answers with [file].
final class FakePhotoPicker implements IPhotoPicker {
  String? file;

  @override
  Future<String?> pick(ImageSource source) async => file;

  @override
  Future<String?> takeInterrupted() async => null;
}

final class FakeUpdates implements IUpdateService {
  UpdateCheck next = const UpToDate();

  @override
  Future<UpdateCheck> check() async => next;

  @override
  Future<bool> openDownload(UpdateInfo info) async => true;
}

/// The whole app (real router, providers and services) over in-memory fakes.
final class AppHarness {
  AppHarness(this.tester) {
    dir = Directory.systemTemp.createTempSync('reflect_app');
    addTearDown(() => dir.deleteSync(recursive: true));
  }

  final WidgetTester tester;
  late final Directory dir;
  final storage = FakeSecureStorage();
  final journal = InMemoryFileStore();
  final draftFile = InMemoryFileStore();
  final FakeAttachmentStore photos = FakeAttachmentStore();
  final documents = FakeDocuments();
  final clock = FixedClock(testNow);
  final biometric = FakeBiometricAuth(available: false);
  final reminders = FakeReminderScheduler();
  final backupPicker = FakeBackupPicker();
  final updates = FakeUpdates();
  final photoPicker = FakePhotoPicker();
  late final ProviderContainer container;

  SessionNotifier get session => container.read(sessionProvider.notifier);
  AuthStatus get status => container.read(sessionProvider);
  List<JournalEntry> get entries =>
      container.read(entriesProvider).requireValue;

  /// Starts the app. With [pin] it holds [entries] and is unlocked; without,
  /// it is a first run past the welcome pages.
  Future<void> start({
    String? pin = testPin,
    List<JournalEntry> entries = const [],
    List<Override> overrides = const [],
  }) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(500, 2600);
    addTearDown(tester.view.reset);
    final appearance = await AppearanceController.load();
    final cache = Directory('${dir.path}/cache')..createSync();
    container = ProviderContainer(
      overrides: [
        secureStorageProvider.overrideWithValue(storage),
        fileStoreProvider.overrideWithValue(journal),
        attachmentStoreProvider.overrideWithValue(photos),
        draftsProvider.overrideWithValue(
          Drafts(fileStore: draftFile, cipher: const CipherService()),
        ),
        entryFileStoreProvider.overrideWithValue(
          EntryFileStore(() async => Directory('${dir.path}/files')),
        ),
        handoffCacheProvider.overrideWithValue(HandoffCache(() async => cache)),
        documentsProvider.overrideWithValue(documents),
        backupFilePickerProvider.overrideWithValue(backupPicker),
        photoPickerProvider.overrideWithValue(photoPicker),
        keyDerivationProvider.overrideWithValue(FakeKeyDerivation()),
        biometricAuthProvider.overrideWithValue(biometric),
        clockProvider.overrideWithValue(clock),
        reminderSchedulerProvider.overrideWithValue(reminders),
        appearanceProvider.overrideWithValue(appearance),
        appVersionProvider.overrideWith((ref) async => '1.0.0'),
        updateServiceProvider.overrideWithValue(updates),
        starPromptProvider.overrideWith((_) => fakeStarPrompt()),
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
    await storage.write(key: 'reflect_onboarding_seen', value: '1');
    if (pin != null) {
      await tester.runAsync(() async {
        final auth = container.read(pinAuthServiceProvider);
        final created = await auth.setupPin(pin);
        await auth.markRecoveryOffered();
        if (entries.isNotEmpty) {
          await container
              .read(journalRepositoryProvider)
              .save(entries, created.key, created.salt);
        }
      });
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ReflectApp(),
      ),
    );
    await settle();
    if (pin != null) await unlock(pin);
  }

  /// Lets real I/O and isolates finish, then draws.
  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Waits, without moving the app's clock on to its idle lock, until [done].
  /// A recovery key is wrapped with the real Argon2, which takes seconds.
  Future<void> settleUntil(bool Function() done) async {
    for (var i = 0; i < 600 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(done(), isTrue, reason: 'the expected state was never reached');
    await settle();
  }

  /// Stores a photo under [id] as the app would.
  Future<void> addPhoto(String id,
      [List<int> jpeg = const [1, 2, 3, 4]]) async {
    await tester.runAsync(() async {
      await photos.write(
        id,
        await const PhotoCipher().encrypt(
          Uint8List.fromList(jpeg),
          session.dataKey,
          session.salt,
        ),
      );
    });
  }

  /// Changes the journal as a screen would.
  Future<void> change(
    Future<void> Function(EntriesNotifier journal) changes,
  ) async {
    var done = false;
    changes(container.read(entriesProvider.notifier))
        .then((_) => done = true)
        .ignore();
    await settleUntil(() => done);
  }

  Future<void> unlock(String pin) async {
    session.unlock(pin).ignore();
    await settle();
  }

  Future<void> open(String route) async {
    container.read(appRouterProvider).push<void>(route).ignore();
    await settle();
  }

  Future<void> go(String route) async {
    container.read(appRouterProvider).go(route);
    await settle();
  }

  Future<void> tap(Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await settle();
  }

  Future<void> tapText(String text) => tap(find.text(text).last);

  Future<void> type(String label, String text) async {
    await tester.enterText(find.widgetWithText(TextField, label), text);
    await tester.pump();
  }

  /// What a fresh launch would read from the journal file with [pin].
  Future<List<JournalEntry>> stored([String pin = testPin]) async {
    final read = await tester.runAsync(() async {
      final salt =
          (await container.read(pinAuthServiceProvider).currentSalt())!;
      final key = await FakeKeyDerivation().deriveKey(pin: pin, salt: salt);
      return container.read(journalRepositoryProvider).load(key);
    });
    return read!;
  }

  /// The data key [pin] gives now.
  Future<Uint8List> keyFor(String pin) async {
    final salt = await tester.runAsync(
      () => container.read(pinAuthServiceProvider).currentSalt(),
    );
    return FakeKeyDerivation().deriveKey(pin: pin, salt: salt!);
  }
}
