import 'dart:convert';
import 'dart:io';

import 'package:core_backup/core_backup.dart';
import 'package:core_update/core_update.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/router/app_router.dart';
import 'package:reflect/src/features/auth/providers/auth_providers.dart';
import 'package:reflect/src/features/backup/screens/backup_screen.dart';
import 'package:reflect/src/features/entries/models/entry_draft.dart';
import 'package:reflect/src/features/settings/providers/settings_providers.dart';

import '../support/app_harness.dart';

void main() {
  Future<AppHarness> openSettings(
    WidgetTester tester, {
    bool fingerprint = false,
  }) async {
    final app = AppHarness(tester);
    app.biometric.available = fingerprint;
    await app.start(entries: [entry('a', title: 'Kept')]);
    await app.go(AppRoutes.settings);
    return app;
  }

  Switch switchIn(WidgetTester tester, String title) => tester.widget<Switch>(
        find.descendant(
          of: find.ancestor(
            of: find.text(title),
            matching: find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == 'SettingsTile',
            ),
          ),
          matching: find.byType(Switch),
        ),
      );

  Finder switchFinder(String title) => find.descendant(
        of: find.ancestor(
          of: find.text(title),
          matching: find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'SettingsTile',
          ),
        ),
        matching: find.byType(Switch),
      );

  group('erase all data', () {
    /// Turns everything on, then erases through the dialog.
    Future<AppHarness> eraseWithEverythingOn(WidgetTester tester) async {
      final app = await openSettings(tester, fingerprint: true);
      await app.tap(switchFinder('Fingerprint unlock'));
      await app.tap(switchFinder('Daily reminder'));
      await app.tapText('Daily writing goal');
      await app.tapText('Write 250 words a day');
      await app.tapText('Auto-lock after');
      await app.tapText('5 minutes');
      final backups = app.container.read(autoBackupServiceProvider);
      await backups.setPassphrase('old owner passphrase');
      await backups.setFolder(
        const BackupFolderSelection(uri: 'content://old', name: 'Old'),
      );
      await backups.setInterval(BackupInterval.daily);
      app.container
          .read(draftsProvider)
          .update('new', const EntryDraft(body: 'Half a thought'));
      await app.photos.write('p1', app.journal.bytes!);

      await app.tapText('Erase all data');
      await app.tapText('Erase everything');
      return app;
    }

    testWidgets('leaves no journal, password, photo, draft or setting behind',
        (tester) async {
      final app = await eraseWithEverythingOn(tester);

      expect(app.status, AuthStatus.needsSetup);
      expect(app.journal.bytes, isNull);
      expect(app.draftFile.bytes, isNull);
      expect(app.photos.files, isEmpty);
      expect(app.reminders.scheduled, isNull);
      expect(app.storage.store, isEmpty);
    });

    testWidgets('the next journal starts with the settings of a new install',
        (tester) async {
      final app = await eraseWithEverythingOn(tester);
      await app.type('Password', 'another-one');
      await app.type('Confirm password', 'another-one');
      await app.tapText('Create password');
      await app.tapText('Not now — I can do this in Settings');
      await app.go(AppRoutes.settings);

      expect(switchIn(tester, 'Fingerprint unlock').value, isFalse);
      expect(switchIn(tester, 'Daily reminder').value, isFalse);
      expect(find.text('Write 250 words a day'), findsNothing);
      expect(find.text('2 minutes'), findsOneWidget);
    });

    testWidgets('cancelling keeps everything', (tester) async {
      final app = await openSettings(tester);
      await app.tapText('Erase all data');
      await app.tapText('Cancel');
      expect((await app.stored()).single.title, 'Kept');
    });
  });

  testWidgets('the auto-lock time chosen is the one that locks',
      (tester) async {
    final app = await openSettings(tester);
    await app.tapText('Auto-lock after');
    await app.tapText('30 seconds');
    expect(app.container.read(autoLockProvider).inSeconds, 30);
    await tester.pump(const Duration(seconds: 31));
    expect(app.status, AuthStatus.locked);
  });

  testWidgets('Lock now locks', (tester) async {
    final app = await openSettings(tester);
    await app.tapText('Lock now');
    expect(app.status, AuthStatus.locked);
    expect(find.text('Kept'), findsNothing);
  });

  testWidgets('fingerprint unlock turns on and off, and says when it cannot',
      (tester) async {
    final app = await openSettings(tester, fingerprint: true);
    app.biometric.authenticates = false;
    await app.tap(switchFinder('Fingerprint unlock'));
    expect(
      find.text('Biometric unlock could not be turned on'),
      findsOneWidget,
    );
    app.biometric.authenticates = true;
    await app.tap(switchFinder('Fingerprint unlock'));
    expect(switchIn(tester, 'Fingerprint unlock').value, isTrue);
    await app.tap(switchFinder('Fingerprint unlock'));
    expect(switchIn(tester, 'Fingerprint unlock').value, isFalse);
    expect(app.storage.store.keys, isNot(contains('reflect_biometric_key')));
  });

  testWidgets('a wrong password does not give a new recovery key',
      (tester) async {
    final app = await openSettings(tester);
    await app.tapText('Recovery key');
    await tester.enterText(find.byType(TextField).last, '999999');
    await app.tapText('Confirm');
    expect(find.text('Incorrect password'), findsOneWidget);
    expect(app.storage.store.keys, isNot(contains('reflect_recovery_wrap')));
  });

  testWidgets('the writing goal can be chosen and turned off', (tester) async {
    final app = await openSettings(tester);
    await app.tapText('Daily writing goal');
    await app.tapText('Write 1 entry a day');
    expect(find.text('Write 1 entry a day'), findsOneWidget);
    expect(app.storage.store['reflect_writing_goal'], 'entries:1');
    await app.tapText('Daily writing goal');
    await app.tapText('No goal');
    expect(find.text('Off'), findsWidgets);
    expect(app.storage.store, isNot(contains('reflect_writing_goal')));
  });

  testWidgets('the daily reminder is scheduled, retimed and cancelled',
      (tester) async {
    final app = await openSettings(tester);
    app.reminders.permissionGranted = false;
    await app.tap(switchFinder('Daily reminder'));
    expect(find.textContaining('Notifications are turned off'), findsOneWidget);
    expect(app.reminders.scheduled, isNull);

    app.reminders.permissionGranted = true;
    await app.tap(switchFinder('Daily reminder'));
    expect(app.reminders.scheduled, (21, 0));
    await app.tapText('Reminder time');
    await app.tapText('AM');
    await app.tapText('OK');
    expect(app.reminders.scheduled, (9, 0));
    await app.tap(switchFinder('Daily reminder'));
    expect(app.reminders.scheduled, isNull);
  });

  testWidgets('the year book waits for something to print', (tester) async {
    final app = AppHarness(tester);
    await app.start();
    await app.go(AppRoutes.settings);
    await app.tapText('Export year book (PDF)');
    expect(find.textContaining('Write a few entries first'), findsOneWidget);
  });

  testWidgets('the year book of a year is handed over as a PDF',
      (tester) async {
    final app = await openSettings(tester);
    // The test bundle answers within the call, which Future.wait over the
    // fonts cannot take; the platform's bundle never does.
    final assets = Platform.environment['UNIT_TEST_ASSETS']!;
    tester.binding.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
      final path = Uri.decodeFull(utf8.decode(message!.buffer.asUint8List()));
      return ByteData.sublistView(File('$assets/$path').readAsBytesSync());
    });
    String? shared;
    List<int>? head;
    app.documents.onHandedOver = (file, name, type) async {
      shared = '$name $type';
      head = file.readAsBytesSync().sublist(0, 4);
    };
    await app.tapText('Export year book (PDF)');
    await app.tapText('2026');
    await app.settleUntil(() => shared != null);
    expect(shared, contains('2026'));
    expect(String.fromCharCodes(head!), '%PDF');
  });

  testWidgets('update checks say what they found and can be turned off',
      (tester) async {
    final app = await openSettings(tester);
    await app.tapText('Check now');
    expect(find.byType(SnackBar), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.text('Check now')))
        .removeCurrentSnackBar();
    app.updates.next = const UpdateCheckFailed('No connection.');
    await app.tapText('Check now');
    expect(
      find.text("Couldn't check for updates. No connection."),
      findsOneWidget,
    );
    await app.tap(switchFinder('Check for updates'));
    expect(app.storage.store[updateAutoCheckKey], 'false');
    expect(switchIn(tester, 'Check for updates').value, isFalse);
  });

  testWidgets('Backup and Tags open their screens', (tester) async {
    final app = await openSettings(tester);
    await app.tapText('Tags');
    expect(find.textContaining('Tags you add to entries'), findsOneWidget);
    await app.go(AppRoutes.settings);
    await app.tapText('Backup');
    expect(find.byType(BackupScreen), findsOneWidget);
  });
}
