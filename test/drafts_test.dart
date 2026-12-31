import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/core/security/file_sharer.dart';
import 'package:reflect/src/core/security/handoff_cache.dart';
import 'package:reflect/src/features/attachments/models/entry_file.dart';
import 'package:reflect/src/features/entries/models/entry_draft.dart';
import 'package:reflect/src/features/entries/services/drafts.dart';

import 'fakes/fakes.dart';

Uint8List _bytes(int seed) => Uint8List.fromList(List.filled(32, seed));

void main() {
  group('Drafts', () {
    const text = EntryDraft(title: 'T', body: 'secret', mood: 2, tags: ['a']);
    late InMemoryFileStore file;
    late Drafts drafts;

    Drafts make() => Drafts(fileStore: file, cipher: const CipherService());

    setUp(() async {
      file = InMemoryFileStore();
      drafts = make();
      await drafts.unlock(key: _bytes(1), salt: _bytes(9));
    });

    test('a lock writes the text encrypted and forgets it', () async {
      drafts.update('new', text);
      final written = drafts.lock();
      expect(drafts['new'], isNull);
      await written;
      expect(String.fromCharCodes(file.bytes!), isNot(contains('secret')));
      drafts.update('new', text);
      expect(drafts['new'], isNull, reason: 'locked');
    });

    test('unlocking right after a lock waits for its write', () async {
      drafts.update('new', text);
      drafts.lock().ignore();
      await drafts.unlock(key: _bytes(1), salt: _bytes(9));
      expect(drafts['new'], text);
    });

    test('only an editor still on screen is resumed, once', () async {
      drafts
        ..opened('a')
        ..update('a', text);
      await drafts.lock();
      drafts = make();
      await drafts.unlock(key: _bytes(1), salt: _bytes(9));
      expect(drafts.takeInterrupted(), 'a');
      expect(drafts.takeInterrupted(), isNull);

      drafts.opened('a');
      await drafts.closed('a');
      await drafts.lock();
      await drafts.unlock(key: _bytes(1), salt: _bytes(9));
      expect(drafts.takeInterrupted(), isNull);
      expect(drafts['a'], text);
    });

    test('an open editor with nothing unsaved is not resumed', () async {
      drafts.opened('new');
      await drafts.lock();
      expect(file.bytes, isNull);
      await drafts.unlock(key: _bytes(1), salt: _bytes(9));
      expect(drafts.takeInterrupted(), isNull);
    });

    test('drafts follow a new key', () async {
      drafts.update('new', text);
      await drafts.rekey(
        oldKey: _bytes(1),
        newKey: _bytes(2),
        newSalt: _bytes(8),
      );
      await drafts.unlock(key: _bytes(2), salt: _bytes(8));
      expect(drafts['new'], text);
    });

    test('a file under another key does not stop the unlock', () async {
      drafts.update('new', text);
      await drafts.lock();
      await drafts.unlock(key: _bytes(2), salt: _bytes(8));
      expect(drafts['new'], isNull);
    });

    test('the chosen date and the files are kept', () async {
      final full = EntryDraft(
        body: 'old journal',
        files: const [
          EntryFile(id: 'f', name: 'خط.pdf', type: 't', size: 3, key: 'k'),
        ],
        date: DateTime(1998, 4, 2, 7, 30),
      );
      drafts.update('new', full);
      await drafts.lock();
      expect(String.fromCharCodes(file.bytes!), isNot(contains('.pdf')));
      await drafts.unlock(key: _bytes(1), salt: _bytes(9));
      expect(drafts['new'], full);
      expect(drafts.fileIds, {'f'});
    });

    test('a draft of the version before dates and files loads', () async {
      final payload = await const CipherService().encrypt(
        plaintext: jsonEncode({
          'open': 'new',
          'drafts': {
            'new': {
              'title': 'T',
              'body': 'secret',
              'mood': 2,
              'tags': ['a'],
              'photoIds': <String>[],
            },
          },
        }),
        keyBytes: _bytes(1),
        salt: _bytes(9),
      );
      file.bytes = payload.toBytes();
      await drafts.unlock(key: _bytes(1), salt: _bytes(9));
      expect(drafts['new'], text);
      expect(drafts['new']!.date, isNull);
    });

    test('discarding the last draft removes the file', () async {
      drafts.update('new', text);
      await drafts.flush();
      expect(file.bytes, isNotNull);
      await drafts.discard('new');
      expect(file.bytes, isNull);
    });
  });

  group('sharing', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late Directory dir;
    late HandoffCache cache;
    late FakeDocuments documents;
    late FileSharer sharer;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('reflect_share');
      cache = HandoffCache(() async => dir);
      documents = FakeDocuments();
      sharer = FileSharer(cache: cache, documents: documents);
      WidgetsBinding.instance
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Future<bool> share({bool prepared = true}) => sharer.share(
          name: 'book.pdf',
          type: 'application/pdf',
          subject: 's',
          prepare: (file) async {
            await file.writeAsBytes([1, 2]);
            return prepared;
          },
        );

    test('the file is there for the sheet and gone afterwards', () async {
      var seen = '';
      documents.onHandedOver = (file, name, _) async {
        seen = name;
        expect(file.readAsBytesSync(), [1, 2]);
        // The share plugin hands out a copy of its own.
        File('${dir.path}/share_plus/book.pdf').createSync(recursive: true);
      };
      expect(await share(), isTrue);
      expect(seen, 'book.pdf');
      expect(dir.listSync(), isEmpty);
    });

    test('a sheet that fails leaves nothing either', () async {
      documents.onHandedOver = (_, __, ___) async => throw StateError('no app');
      await expectLater(share(), throwsStateError);
      expect(dir.listSync(), isEmpty);
    });

    test('a file the user decides against is not shared', () async {
      documents.onHandedOver = (_, __, ___) async => fail('shared');
      expect(await share(prepared: false), isFalse);
      expect(dir.listSync(), isEmpty);
    });

    test('clearing keeps a backup still to be restored', () async {
      final backup = File('${dir.path}/picked.rfbackup')..createSync();
      File('${dir.path}/photo.jpg').createSync();
      await cache.clear(keep: backup.path);
      expect(dir.listSync().single.path, backup.path);
    });

    test('clearing leaves a folder in use, and a restart does not', () async {
      final folder = await cache.borrow();
      final other = File('${dir.path}/photo.jpg')..createSync();
      await cache.clear();
      expect(dir.listSync().single.path, folder.path);

      other.createSync();
      await HandoffCache(() async => dir).clearAbandoned();
      expect(dir.listSync().single.path, other.path);
    });
  });
}
