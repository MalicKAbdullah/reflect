import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/core/interfaces/documents.dart';
import 'package:reflect/src/core/interfaces/file_cipher.dart';
import 'package:reflect/src/core/security/file_sharer.dart';
import 'package:reflect/src/core/security/foreground_work.dart';
import 'package:reflect/src/core/security/handoff_cache.dart';
import 'package:reflect/src/features/attachments/data/entry_file_store.dart';
import 'package:reflect/src/features/attachments/models/entry_file.dart';
import 'package:reflect/src/features/attachments/services/entry_files.dart';
import 'package:reflect/src/features/attachments/services/photo_cipher.dart';
import 'package:reflect/src/features/backup/services/backup_service.dart';
import 'package:reflect/src/features/entries/models/journal_entry.dart';

import 'fakes/fakes.dart';

const _passphrase = 'correct horse';

JournalEntry entry(
  String id, {
  String body = 'reflections',
  DateTime? createdAt,
  DateTime? updatedAt,
  List<String> tags = const [],
  List<String> photoIds = const [],
  List<EntryFile> files = const [],
}) {
  final created = createdAt ?? DateTime(2026, 7, 1, 9);
  return JournalEntry(
    id: id,
    title: 'Title $id',
    body: body,
    mood: 4,
    tags: tags,
    photoIds: photoIds,
    files: files,
    createdAt: created,
    updatedAt: updatedAt ?? created,
  );
}

/// The attachments of one phone.
final class _Phone {
  _Phone(this.dir, int seed)
      : dataKey = Uint8List.fromList(List.filled(32, seed));

  final Directory dir;
  final Uint8List dataKey;
  final Uint8List dataSalt = Uint8List(32);
  final FakeAttachmentStore photos = FakeAttachmentStore();

  late final EntryFiles files = () {
    final cache = HandoffCache(() async => Directory('${dir.path}/cache'));
    final documents = FakeDocuments();
    return EntryFiles(
      store: EntryFileStore(() async => Directory('${dir.path}/files')),
      cipher: const DartFileCipher(),
      documents: documents,
      cache: cache,
      sharer: FileSharer(cache: cache, documents: documents),
      work: ForegroundWork(keepScreenOn: (_) {}),
    );
  }();

  late final BackupService backups = BackupService(
    keyDerivation: FakeKeyDerivation(),
    cipher: const CipherService(),
    photos: photos,
    files: files,
    appVersion: () async => '9.9.9',
    clock: FixedClock(DateTime(2026, 7, 5, 10)),
  );

  int _next = 0;

  File newFile() {
    dir.createSync(recursive: true);
    return File('${dir.path}/${_next++}');
  }

  Future<void> addPhoto(String id, List<int> jpeg) async => photos.write(
        id,
        await const PhotoCipher()
            .encrypt(Uint8List.fromList(jpeg), dataKey, dataSalt),
      );

  Future<EntryFile> addFile(String name, List<int> contents) => files.add(
        PickedDocument(
          uri: (newFile()..writeAsBytesSync(contents)).uri,
          name: name,
          type: 'application/pdf',
        ),
      );

  File sealed(EntryFile file) => File('${dir.path}/files/${file.id}.bin');

  Future<(File, int)> export(List<JournalEntry> entries) async {
    final backup = newFile();
    final unreadable = await backups.export(
      entries: entries,
      passphrase: _passphrase,
      dataKey: dataKey,
      to: backup,
    );
    return (backup, unreadable);
  }

  Future<OpenedBackup> open(File backup, {String passphrase = _passphrase}) =>
      backups.open(
        backup: backup,
        passphrase: passphrase,
        unpackTo: Directory('${dir.path}/unpacked${_next++}')
          ..createSync(recursive: true),
        dataKey: dataKey,
        dataSalt: dataSalt,
      );

  Future<Uint8List> jpeg(OpenedBackup backup, String id) async =>
      (await const PhotoCipher()
          .decrypt(backup.photos[id]!.readAsBytesSync(), dataKey))!;

  Future<Uint8List> contents(EntryFile file, File sealed) async {
    final out = newFile();
    await const DartFileCipher()
        .unseal(from: sealed, to: out.uri, key: file.keyBytes);
    return out.readAsBytesSync();
  }
}

/// A backup as Reflect 1.15.0 and older wrote them.
Future<String> _oldBackup(
  int version,
  Map<String, dynamic> document,
) async {
  final salt = await const CipherService().generateSalt();
  final key = await FakeKeyDerivation().deriveKey(pin: _passphrase, salt: salt);
  final payload = await const CipherService().encrypt(
    plaintext: jsonEncode(document),
    keyBytes: key,
    salt: salt,
  );
  return jsonEncode({
    'formatVersion': version,
    'app': 'reflect',
    'appVersion': '1.1.0',
    'createdAt': '2026-01-01T00:00:00.000',
    'entryCount': 1,
    'salt': base64Encode(salt),
    'nonce': base64Encode(payload.nonce),
    'ciphertext': base64Encode(payload.ciphertext),
  });
}

void main() {
  late Directory dir;
  late _Phone phone;
  late _Phone newPhone;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('reflect_backup');
    phone = _Phone(Directory('${dir.path}/old'), 1);
    newPhone = _Phone(Directory('${dir.path}/new'), 2);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Matcher failsWith(BackupError error) => throwsA(
        isA<BackupException>().having((e) => e.error, 'error', error),
      );

  final jpegA = List.generate(600, (i) => i % 251);
  final jpegB = [0xFF, 0xD8, 9, 9, 9];
  final pdf = List.generate(700000, (i) => i % 253);

  test('entries, photos and files move to another phone', () async {
    await phone.addPhoto('ph-a', jpegA);
    await phone.addPhoto('ph-b', jpegB);
    final letter = await phone.addFile('خط أمي 2003.pdf', pdf);
    final empty = await phone.addFile('empty', const []);
    final entries = [
      entry('a', body: 'emoji 🌙 and «quotes»', tags: ['grateful']),
      entry(
        'b',
        createdAt: DateTime(1998, 12, 31, 23, 59),
        photoIds: ['ph-a', 'ph-b'],
        files: [letter, empty],
      ),
    ];
    final (backup, unreadable) = await phone.export(entries);
    expect(unreadable, 0);

    final opened = await newPhone.open(backup);
    expect(opened.entries, entries);
    expect(opened.unreadable, 0);
    expect(await newPhone.jpeg(opened, 'ph-a'), jpegA);
    expect(await newPhone.jpeg(opened, 'ph-b'), jpegB);
    expect(await newPhone.contents(letter, opened.files[letter.id]!), pdf);
    expect(await newPhone.contents(empty, opened.files[empty.id]!), isEmpty);
  });

  test('the file says what it is and shows nothing private', () async {
    final letter = await phone.addFile('letter-to-mum.pdf', pdf);
    final (backup, _) = await phone.export([
      entry('a', body: 'deeply private thought', files: [letter]),
    ]);
    final raw = backup.readAsStringSync();
    for (final secret in ['private', 'Title a', 'to-mum', letter.key]) {
      expect(raw, isNot(contains(secret)));
    }
    // What a Reflect that knows formats 1 and 2 reads before it answers that
    // the backup needs a newer version.
    final document = jsonDecode(raw) as Map<String, dynamic>;
    expect(document['formatVersion'], 3);
    for (final field in ['salt', 'nonce', 'ciphertext']) {
      expect(base64Decode(document[field] as String), isNotEmpty);
    }
    expect(document['app'], 'reflect');
    expect(document['appVersion'], '9.9.9');
    expect(document['createdAt'], '2026-07-05T10:00:00.000');
    expect(document['entryCount'], 1);
    expect(document['photoCount'], 0);
    expect(document['fileCount'], 1);
  });

  test('a format 1 backup (entries only) still opens', () async {
    final backup = phone.newFile()
      ..writeAsStringSync(
        await _oldBackup(1, {
          'entries': [
            entry('old-1').toJson()
              ..remove('photoIds')
              ..remove('files'),
          ],
        }),
      );
    final opened = await newPhone.open(backup);
    expect(opened.entries, [entry('old-1')]);
    expect(opened.unreadable, 0);
  });

  test('a format 2 backup (photos in the document) still opens', () async {
    final backup = phone.newFile()
      ..writeAsStringSync(
        await _oldBackup(2, {
          'entries': [
            entry('a', photoIds: ['ph-a', 'gone']).toJson()..remove('files'),
          ],
          'attachments': {'ph-a': base64Encode(jpegA)},
        }),
      );
    final opened = await newPhone.open(backup);
    expect(opened.entries.single.files, isEmpty);
    expect(await newPhone.jpeg(opened, 'ph-a'), jpegA);
    expect(opened.unreadable, 1, reason: 'the old app left one out');
  });

  test('what is missing or damaged on the phone is counted', () async {
    await phone.addPhoto('ph-a', jpegA);
    final good = await phone.addFile('good', pdf);
    final cut = await phone.addFile('cut', pdf);
    final gone = await phone.addFile('gone', pdf);
    final bytes = phone.sealed(cut).readAsBytesSync();
    phone.sealed(cut).writeAsBytesSync(bytes.sublist(0, 65552));
    phone.sealed(gone).deleteSync();
    final (backup, unreadable) = await phone.export([
      entry('a', photoIds: ['ph-a', 'no'], files: [good, cut, gone]),
    ]);
    expect(unreadable, 3);

    final opened = await newPhone.open(backup);
    expect(opened.photos.keys, ['ph-a']);
    expect(opened.files.keys, [good.id]);
    expect(opened.unreadable, 3);
  });

  group('damage to the backup', () {
    late EntryFile first;
    late EntryFile second;
    late File backup;
    late List<String> lines;

    setUp(() async {
      first = await phone.addFile('first', pdf);
      second = await phone.addFile('second', pdf);
      (backup, _) = await phone.export([
        entry('a', files: [first, second]),
      ]);
      lines = backup.readAsStringSync().split('\n');
      // Head, start of the list, three lines for each file, end.
      expect(lines, hasLength(9));
    });

    Future<OpenedBackup> openLines(List<String> changed) =>
        newPhone.open(backup..writeAsStringSync(changed.join('\n')));

    test('loses only the file it hits', () async {
      for (final changed in [
        [...lines]..[3] = lines[3].replaceRange(5000, 5001, '!'),
        [...lines]..removeAt(3),
        [...lines]
          ..[2] = lines[3]
          ..[3] = lines[2],
      ]) {
        final opened = await openLines(changed);
        expect(opened.files.keys, [second.id]);
        expect(opened.unreadable, 1);
      }
    });

    test('a backup that was cut short says what is missing', () async {
      final opened = await openLines([...lines.take(6), 'half a li']);
      expect(opened.entries, hasLength(1));
      expect(opened.files.keys, [first.id]);
      expect(opened.unreadable, 1);
    });

    test('two files that changed places are both refused', () async {
      final opened = await openLines([
        for (final line in lines)
          line.contains(first.id)
              ? line.replaceAll(first.id, second.id)
              : line.replaceAll(second.id, first.id),
      ]);
      expect(opened.files, isEmpty);
      expect(opened.unreadable, 2);
    });
  });

  test('a wrong passphrase and a changed journal are refused', () async {
    final (backup, _) = await phone.export([entry('a')]);
    await expectLater(
      newPhone.open(backup, passphrase: 'wrong horse'),
      failsWith(BackupError.wrongPassphrase),
    );
    final raw = backup.readAsStringSync();
    final at = raw.indexOf('"ciphertext":"') + 14;
    backup.writeAsStringSync(
      raw.replaceRange(at, at + 1, raw[at] == 'A' ? 'B' : 'A'),
    );
    await expectLater(
      newPhone.open(backup),
      failsWith(BackupError.wrongPassphrase),
    );
  });

  test('a file that is no backup is refused', () async {
    for (final junk in ['not json', '{"formatVersion": 1}', '[]', '']) {
      await expectLater(
        newPhone.open(phone.newFile()..writeAsStringSync(junk)),
        failsWith(BackupError.invalidFormat),
        reason: junk,
      );
    }
    await expectLater(
      newPhone.open(phone.newFile()..writeAsBytesSync([0xFF, 0xD8, 10, 1])),
      failsWith(BackupError.invalidFormat),
    );
  });

  test('a future format version is rejected', () async {
    final (backup, _) = await phone.export([entry('a')]);
    backup.writeAsStringSync(
      backup.readAsStringSync().replaceFirst(
            '"formatVersion":3',
            '"formatVersion":99',
          ),
    );
    await expectLater(
      newPhone.open(backup),
      failsWith(BackupError.unsupportedVersion),
    );
  });

  test('an attachment id that is a path is refused', () async {
    final (backup, _) = await phone.export([
      entry('a', photoIds: ['../../journal']),
    ]);
    await expectLater(
      newPhone.open(backup),
      failsWith(BackupError.invalidFormat),
    );
  });

  test('a journal with a 200 MB file is backed up and opened in pieces',
      () async {
    const megabytes = 200;
    final block = Uint8List.fromList(List.generate(1 << 20, (i) => i % 251));
    final large = phone.newFile();
    final out = large.openSync(mode: FileMode.write);
    for (var i = 0; i < megabytes; i++) {
      out.writeFromSync(block);
    }
    out.closeSync();
    final video = await phone.files.add(
      PickedDocument(uri: large.uri, name: 'v.mp4', type: 'video/mp4'),
    );

    final before = ProcessInfo.maxRss;
    final time = Stopwatch()..start();
    var longestStall = 0;
    final tick = Stopwatch()..start();
    final frames =
        Stream<void>.periodic(const Duration(milliseconds: 5)).listen((_) {
      if (tick.elapsedMilliseconds > longestStall) {
        longestStall = tick.elapsedMilliseconds;
      }
      tick.reset();
    });
    final (backup, _) = await phone.export([
      entry('a', files: [video]),
    ]);
    final exportedIn = time.elapsedMilliseconds;
    final opened = await newPhone.open(backup);
    await frames.cancel();
    final grownBy = (ProcessInfo.maxRss - before) >> 20;
    // ignore: avoid_print
    print('200 MB: exported in $exportedIn ms, opened in '
        '${time.elapsedMilliseconds - exportedIn} ms, '
        'backup ${backup.lengthSync() >> 20} MB, peak memory +$grownBy MB, '
        'longest stall of the main isolate $longestStall ms');
    expect(opened.unreadable, 0);
    expect(opened.files.keys, [video.id]);
    expect(grownBy, lessThan(100));
    expect(longestStall, lessThan(100));
  }, timeout: const Timeout(Duration(minutes: 5)));

  group('merge', () {
    test('adds new ids and keeps untouched entries', () {
      final existing = [entry('a'), entry('b')];
      final imported = [entry('c', createdAt: DateTime(2026, 7, 4))];
      final merged = BackupService.merge(existing, imported);
      expect(merged.map((e) => e.id).toSet(), {'a', 'b', 'c'});
    });

    test('newer updatedAt wins on id clashes — either direction', () {
      final older = entry('a', body: 'old', updatedAt: DateTime(2026, 7, 1));
      final newer = entry('a', body: 'new', updatedAt: DateTime(2026, 7, 3));

      expect(
        BackupService.merge([older], [newer]).single.body,
        'new',
      );
      expect(
        BackupService.merge([newer], [older]).single.body,
        'new',
      );
    });

    test('equal timestamps keep the existing entry', () {
      final mine = entry('a', body: 'mine');
      final theirs = entry('a', body: 'theirs');
      expect(BackupService.merge([mine], [theirs]).single.body, 'mine');
    });

    test('result is sorted newest-created first', () {
      final merged = BackupService.merge(
        [entry('old', createdAt: DateTime(2026, 1, 1))],
        [entry('new', createdAt: DateTime(2026, 6, 1))],
      );
      expect(merged.map((e) => e.id), ['new', 'old']);
    });
  });

  test('suggested file name is date-stamped', () {
    expect(
      BackupService.suggestedFileName(DateTime(2026, 7, 5)),
      'reflect-2026-07-05.rfbackup',
    );
  });
}
