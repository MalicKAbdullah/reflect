import 'dart:io';
import 'dart:typed_data';

import 'package:core_backup/core_backup.dart';
import 'package:core_crypto/core_crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/core/app_info.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/interfaces/documents.dart';
import 'package:reflect/src/core/security/handoff_backup_folder.dart';
import 'package:reflect/src/core/security/handoff_cache.dart';
import 'package:reflect/src/core/security/sealed_stream.dart';
import 'package:reflect/src/features/attachments/data/entry_file_store.dart';
import 'package:reflect/src/features/attachments/models/entry_file.dart';
import 'package:reflect/src/features/attachments/services/entry_files.dart';
import 'package:reflect/src/features/attachments/widgets/entry_file_row.dart';
import 'package:reflect/src/features/auth/providers/auth_providers.dart';
import 'package:reflect/src/features/entries/models/entry_draft.dart';
import 'package:reflect/src/features/entries/providers/entries_providers.dart';
import 'package:reflect/src/features/entries/services/drafts.dart';

import 'fakes/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const name = 'خط أمي 2003 é.pdf';
  final contents = Uint8List.fromList(List.generate(100000, (i) => i % 253));

  late Directory dir;
  late Directory stored;
  late Directory cache;
  late FakeDocuments documents;
  late InMemoryFileStore journal;
  late InMemoryFileStore draftFile;
  late ProviderContainer container;
  late EntryFiles files;

  ProviderContainer start() => ProviderContainer(
        overrides: [
          secureStorageProvider.overrideWithValue(FakeSecureStorage()),
          fileStoreProvider.overrideWithValue(journal),
          attachmentStoreProvider.overrideWithValue(FakeAttachmentStore()),
          entryFileStoreProvider
              .overrideWithValue(EntryFileStore(() async => stored)),
          handoffCacheProvider
              .overrideWithValue(HandoffCache(() async => cache)),
          documentsProvider.overrideWithValue(documents),
          draftsProvider.overrideWithValue(
            Drafts(fileStore: draftFile, cipher: const CipherService()),
          ),
          appVersionProvider.overrideWith((_) async => '9.9.9'),
          keyDerivationProvider.overrideWithValue(FakeKeyDerivation()),
          biometricAuthProvider.overrideWithValue(FakeBiometricAuth()),
          clockProvider.overrideWithValue(FixedClock(DateTime(2026, 7, 3))),
        ],
      )
        ..listen(sessionProvider, (_, __) {})
        ..listen(entriesProvider, (_, __) {});

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('reflect_files');
    stored = Directory('${dir.path}/files');
    cache = Directory('${dir.path}/cache')..createSync();
    documents = FakeDocuments();
    journal = InMemoryFileStore();
    draftFile = InMemoryFileStore();
    container = start();
    files = container.read(entryFilesProvider);
    WidgetsBinding.instance
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await container.read(sessionProvider.notifier).setup('123456');
    await container.read(entriesProvider.future);
  });
  tearDown(() {
    container.dispose();
    dir.deleteSync(recursive: true);
  });

  File picked() => File('${dir.path}/picked')..writeAsBytesSync(contents);

  Future<EntryFile> add() => files.add(
        PickedDocument(uri: picked().uri, name: name, type: 'application/pdf'),
      );

  File sealed(EntryFile file) => File('${stored.path}/${file.id}.bin');

  List<String> onDisk() => [
        if (stored.existsSync())
          for (final file in stored.listSync()) file.uri.pathSegments.last,
      ];

  test('is stored encrypted, without its name, and the copy goes', () async {
    final file = await add();
    expect(file.name, name);
    expect(file.size, contents.length);
    expect(onDisk(), ['${file.id}.bin']);
    final bytes = sealed(file).readAsBytesSync();
    expect(bytes.sublist(0, 100), isNot(contents.sublist(0, 100)));
    expect(File('${dir.path}/picked').existsSync(), isFalse);
  });

  test('opens in another app and leaves nothing unencrypted', () async {
    final file = await add();
    var opened = 0;
    documents.onHandedOver = (copy, shownName, type) async {
      opened++;
      expect(copy.readAsBytesSync(), contents);
      expect((shownName, type), (name, 'application/pdf'));
    };
    await files.open(file);
    await files.share(file);
    expect(opened, 2);
    expect(cache.listSync(), isEmpty);

    documents.onHandedOver = (_, __, ___) async => throw const NoAppException();
    await expectLater(files.open(file), throwsA(isA<NoAppException>()));
    expect(cache.listSync(), isEmpty);
  });

  test('saves a copy where the user chooses', () async {
    final file = await add();
    expect(await files.save(file), isFalse, reason: 'cancelled');
    documents.target = Uri.file('${dir.path}/saved');
    expect(await files.save(file), isTrue);
    expect(File('${dir.path}/saved').readAsBytesSync(), contents);
  });

  test('a missing or damaged file is reported', () async {
    final file = await add();
    documents
      ..target = Uri.file('${dir.path}/saved')
      ..onHandedOver = (_, __, ___) async => fail('handed over');
    final whole = sealed(file).readAsBytesSync();
    final damage = throwsA(isA<DamagedFileException>());

    sealed(file).writeAsBytesSync(whole.sublist(0, whole.length - 1));
    await expectLater(files.open(file), damage);
    await expectLater(files.save(file), damage);
    expect(documents.discarded, [documents.target]);
    sealed(file).deleteSync();
    await expectLater(files.open(file), damage);
    await expectLater(files.share(file), damage);
    expect(cache.listSync(), isEmpty);
  });

  test('a file that cannot be read leaves nothing behind', () async {
    await expectLater(
      files.add(
        PickedDocument(uri: Uri.file('${dir.path}/no'), name: 'a', type: 'b'),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(onDisk(), isEmpty);
  });

  test('goes with its entry, and with the unsaved changes of it', () async {
    final entries = container.read(entriesProvider.notifier);
    final saved = await add();
    final unsaved = await add();
    final entry = await entries.addEntry(body: 'b', mood: 3, files: [saved]);
    container
        .read(draftsProvider)
        .update(entry.id, EntryDraft(body: 'b', files: [saved, unsaved]));
    expect(onDisk(), hasLength(2));
    await entries.deleteEntry(entry.id);
    expect(onDisk(), isEmpty);
  });

  test('erase-all deletes every file', () async {
    await add();
    await container.read(sessionProvider.notifier).eraseAll();
    expect(stored.existsSync(), isFalse);
  });

  test('an unlock deletes only what nothing refers to', () async {
    final session = container.read(sessionProvider.notifier);
    final kept = await add();
    final unsaved = await add();
    final orphan = await add();
    File('${stored.path}/unfinished.part').createSync();
    await container
        .read(entriesProvider.notifier)
        .addEntry(body: 'b', mood: 3, files: [kept]);
    container
        .read(draftsProvider)
        .update(Drafts.newEntryKey, EntryDraft(body: 'c', files: [unsaved]));
    session.lock();
    await container.read(entriesProvider.future);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(onDisk(), hasLength(4), reason: 'nothing is deleted while locked');

    await session.unlock('123456');
    await container.read(entriesProvider.future);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(onDisk(), unorderedEquals(['${kept.id}.bin', '${unsaved.id}.bin']));
    expect(sealed(orphan).existsSync(), isFalse);
  });

  test('a new password keeps saved and unsaved files readable', () async {
    final session = container.read(sessionProvider.notifier);
    final saved = await add();
    final unsaved = await add();
    await container
        .read(entriesProvider.notifier)
        .addEntry(body: 'b', mood: 3, files: [saved]);
    container
        .read(draftsProvider)
        .update(Drafts.newEntryKey, EntryDraft(body: 'c', files: [unsaved]));

    await session.changePin(oldPin: '123456', newPin: '654321');
    session.lock();
    expect(await session.unlock('654321'), isNotNull);
    expect(container.read(sessionProvider), AuthStatus.unlocked);

    final entry = (await container.read(entriesProvider.future)).single;
    final draft = container.read(draftsProvider)[Drafts.newEntryKey]!;
    var opened = 0;
    documents.onHandedOver = (copy, _, __) async {
      opened++;
      expect(copy.readAsBytesSync(), contents);
    };
    await files.open(entry.files.single);
    await files.open(draft.files.single);
    expect(opened, 2);
  });

  test('neither the name nor the key is readable in the journal', () async {
    final file = await add();
    await container
        .read(entriesProvider.notifier)
        .addEntry(body: 'b', mood: 3, files: [file]);
    final raw = String.fromCharCodes(journal.bytes!);
    expect(raw, isNot(contains('2003')));
    expect(raw, isNot(contains(file.key)));
  });

  test('a restored backup brings files back, merged or not', () async {
    final entries = container.read(entriesProvider.notifier);
    final session = container.read(sessionProvider.notifier);
    final file = await add();
    final entry = await entries.addEntry(body: 'b', mood: 3, files: [file]);
    final backup = File('${dir.path}/backup');
    final backups = container.read(backupServiceProvider);
    await backups.export(
      entries: await entries.future,
      passphrase: 'long passphrase',
      dataKey: session.dataKey,
      to: backup,
    );
    documents.onHandedOver =
        (copy, _, __) async => expect(copy.readAsBytesSync(), contents);

    for (final merge in [true, false]) {
      await entries.deleteEntry(entry.id);
      final later = await add();
      await entries.addEntry(body: 'later', mood: 3, files: [later]);
      final opened = await backups.open(
        backup: backup,
        passphrase: 'long passphrase',
        unpackTo: Directory('${dir.path}/unpacked$merge')..createSync(),
        dataKey: session.dataKey,
        dataSalt: session.salt,
      );
      await entries.importBackup(opened, merge: merge);
      final all = await entries.future;
      expect(all, hasLength(merge ? 2 : 1));
      expect(onDisk(), hasLength(all.length));
      for (final restored in all) {
        await files.open(restored.files.single);
      }
    }
  });

  test('an automatic backup carries files and says what it left out', () async {
    final file = await add();
    final gone = await add();
    sealed(gone).deleteSync();
    await container
        .read(entriesProvider.notifier)
        .addEntry(body: 'b', mood: 3, files: [file, gone]);
    final kept = '${dir.path}/kept';
    final service = AutoBackupService(
      storage: FakeSecureStorage(),
      folder: HandoffBackupFolder(
        const AppDocumentsBackupFolder(),
        cache: container.read(handoffCacheProvider),
        copy: (backup, {required folderUri, required name}) =>
            backup.copy(kept).then((_) {}),
      ),
      keyPrefix: 'reflect',
      fileLabel: 'Reflect',
      fileExtension: 'rfbackup',
    );
    await service.setFolder(const BackupFolderSelection(uri: 'u', name: 'n'));
    await service.setPassphrase('long passphrase');
    final result =
        await service.backupNow(container.read(reflectBackupProducerProvider));
    expect(result, isA<BackupWritten>());
    expect(container.read(unreadableInBackupProvider), 1);
    expect(cache.listSync(), isEmpty);
    expect(File(kept).readAsStringSync(), contains(file.id));
  });

  test('sizes read well', () {
    expect(fileSize(0), '0 B');
    expect(fileSize(2048), '2 KB');
    expect(fileSize(2500000), '2.4 MB');
    expect(fileSize(3 << 30), '3.0 GB');
  });
}
