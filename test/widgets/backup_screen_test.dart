import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/router/app_router.dart';
import 'package:reflect/src/features/attachments/services/photo_cipher.dart';
import 'package:reflect/src/features/entries/models/entry_draft.dart';

import '../support/app_harness.dart';

const _passphrase = 'backup passphrase';
final _jpeg = [1, 2, 3, 4];

void main() {
  late File saved;

  Future<AppHarness> openBackup(WidgetTester tester) async {
    final app = AppHarness(tester);
    await app.start(
      entries: [
        entry('a', title: 'Backed up', photoIds: ['p1']),
        entry('b', title: 'Also backed up'),
      ],
    );
    saved = File('${app.dir.path}/saved.rfbackup');
    app.documents.onHandedOver =
        (file, name, type) async => file.copySync(saved.path);
    await app.addPhoto('p1');
    await app.open(AppRoutes.backup);
    return app;
  }

  Future<void> export(
    AppHarness app, {
    String passphrase = _passphrase,
    String? confirm,
  }) async {
    await app.tester.enterText(find.byType(TextField).at(0), passphrase);
    await app.tester
        .enterText(find.byType(TextField).at(1), confirm ?? passphrase);
    await app.tapText('Export encrypted backup');
  }

  /// Picks [file] as Android does, as a copy of its own.
  Future<void> pick(AppHarness app, File file, {String? passphrase}) async {
    final copy = file.copySync('${app.dir.path}/picked.rfbackup');
    app.backupPicker.file = copy.path;
    await app.tapText('Import backup file');
    if (passphrase == null) return;
    await app.tester.enterText(find.byType(TextField).last, passphrase);
    await app.tapText('Open');
  }

  /// The journal after the backup was made: one entry edited, one deleted,
  /// one new.
  Future<void> moveOn(AppHarness app) async {
    app.clock.current = testNow.add(const Duration(days: 1));
    await app.change((journal) async {
      await journal.updateEntry(
        app.entries
            .singleWhere((e) => e.id == 'a')
            .copyWith(title: 'Edited since'),
      );
      await journal.deleteEntry('b');
      await journal.addEntry(body: 'Written since', mood: 3, title: 'New');
    });
  }

  Future<List<String>> titles(AppHarness app) async =>
      [for (final e in await app.stored()) e.title]..sort();

  testWidgets('a passphrase that is short or mistyped makes no backup',
      (tester) async {
    final app = await openBackup(tester);
    await export(app, passphrase: 'short');
    expect(find.text('Use at least 8 characters'), findsOneWidget);
    await export(app, confirm: 'backup passphrasf');
    expect(find.text('Passphrases do not match'), findsOneWidget);
    expect(saved.existsSync(), isFalse);
  });

  testWidgets('a merge brings back what was deleted and keeps what is newer',
      (tester) async {
    final app = await openBackup(tester);
    await export(app);
    await app.settleUntil(saved.existsSync);
    await moveOn(app);

    await pick(app, saved, passphrase: _passphrase);
    await app.settleUntil(() => find.text('Merge').evaluate().isNotEmpty);
    expect(find.textContaining('2 entries and 1 photo'), findsOneWidget);
    await app.tapText('Merge');
    await app.settleUntil(
      () => find.text('Backup merged into your journal').evaluate().isNotEmpty,
    );

    expect(await titles(app), ['Also backed up', 'Edited since', 'New']);
    expect(File(app.backupPicker.file!).existsSync(), isFalse);
  });

  testWidgets(
      'a replace gives the journal of the backup, photos included, '
      'and keeps unsaved writing', (tester) async {
    final app = await openBackup(tester);
    await export(app);
    await app.settleUntil(saved.existsSync);
    await moveOn(app);
    await app.photos.delete('p1');
    app.container
        .read(draftsProvider)
        .update('new', const EntryDraft(body: 'Unsaved'));

    await pick(app, saved, passphrase: _passphrase);
    await app.settleUntil(() => find.text('Replace').evaluate().isNotEmpty);
    await app.tapText('Replace');
    await app.settleUntil(
      () => find.text('Journal replaced from backup').evaluate().isNotEmpty,
    );

    expect(await titles(app), ['Also backed up', 'Backed up']);
    final key = await app.keyFor(testPin);
    expect(
      await tester.runAsync(
        () => const PhotoCipher().decrypt(app.photos.files['p1']!, key),
      ),
      _jpeg,
    );
    expect(app.container.read(draftsProvider)['new']!.body, 'Unsaved');
  });

  testWidgets(
      'a wrong passphrase, a cancel or a file that is no backup '
      'changes nothing', (tester) async {
    final app = await openBackup(tester);
    await export(app);
    await app.settleUntil(saved.existsSync);
    final writes = app.journal.writeCount;

    app.backupPicker.file = null;
    await app.tapText('Import backup file');
    expect(find.byType(AlertDialog), findsNothing);

    await pick(app, saved);
    await app.tapText('Cancel');

    Future<void> refused(File file, String message) async {
      await pick(app, file, passphrase: 'not the passphrase');
      await app.settleUntil(() => find.text(message).evaluate().isNotEmpty);
      ScaffoldMessenger.of(tester.element(find.text(message)))
          .removeCurrentSnackBar();
      await app.settle();
    }

    await refused(saved, 'Wrong passphrase for this backup');
    final file = File('${app.dir.path}/other');
    await refused(
      file..writeAsStringSync('holiday photos'),
      'Not a Reflect backup file',
    );
    await refused(
      file..writeAsStringSync(jsonEncode({'formatVersion': 99})),
      'This backup needs a newer version of Reflect',
    );

    await pick(app, saved, passphrase: _passphrase);
    await app.settleUntil(() => find.text('Merge').evaluate().isNotEmpty);
    await app.tapText('Cancel');
    expect(app.journal.writeCount, writes);
  });

  testWidgets('a backup missing a photo is made only if the user says so',
      (tester) async {
    final app = await openBackup(tester);
    await app.photos.delete('p1');
    await export(app);
    await app.settleUntil(
      () => find.text('Backup is not complete').evaluate().isNotEmpty,
    );
    await app.tapText('Cancel');
    expect(saved.existsSync(), isFalse);

    await export(app);
    await app.settleUntil(
      () => find.text('Export anyway').evaluate().isNotEmpty,
    );
    await app.tapText('Export anyway');
    await app.settleUntil(saved.existsSync);

    await pick(app, saved, passphrase: _passphrase);
    await app.settleUntil(() => find.text('Merge').evaluate().isNotEmpty);
    expect(
      find.textContaining('1 photo or file is missing or damaged'),
      findsOneWidget,
    );
  });
}
