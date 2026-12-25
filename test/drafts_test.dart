import 'dart:io';
import 'dart:typed_data';

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/core/security/file_sharer.dart';
import 'package:reflect/src/core/security/handoff_cache.dart';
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

    setUp(() {
      dir = Directory.systemTemp.createTempSync('reflect_share');
      cache = HandoffCache(() async => dir);
      WidgetsBinding.instance
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('the file is there for the sheet and gone afterwards', () async {
      final sharer = FileSharer(
        cache: cache,
        sheet: (path, _) async {
          expect(File(path).readAsBytesSync(), [1, 2]);
          // The share plugin hands out a copy of its own.
          File('${dir.path}/share_plus/book.pdf').createSync(recursive: true);
        },
      );
      await sharer.share(
        name: 'book.pdf',
        bytes: Uint8List.fromList([1, 2]),
        subject: 's',
      );
      expect(dir.listSync(), isEmpty);
    });

    test('a sheet that fails leaves nothing either', () async {
      final sharer = FileSharer(
        cache: cache,
        sheet: (_, __) async => throw StateError('no app'),
      );
      await expectLater(
        sharer.share(name: 'b.pdf', bytes: Uint8List(1), subject: 's'),
        throwsStateError,
      );
      expect(dir.listSync(), isEmpty);
    });

    test('clearing keeps a backup still to be restored', () async {
      final backup = await cache.write('picked.rfbackup', Uint8List(1));
      await cache.write('photo.jpg', Uint8List(1));
      await cache.clear(keep: backup.path);
      expect(dir.listSync().single.path, backup.path);
    });
  });
}
