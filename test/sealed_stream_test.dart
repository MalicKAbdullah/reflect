import 'dart:io';

import 'package:cryptography/dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/core/security/sealed_stream.dart';

const int _chunk = 64 * 1024;
const int _sealedChunk = _chunk + 16;

Uint8List _data(int size) =>
    Uint8List.fromList(List.generate(size, (i) => i % 251));

void main() {
  final key = Uint8List.fromList(List.generate(32, (i) => i));

  Matcher damaged() => throwsA(isA<DamagedFileException>());

  test('sizes around the chunk size survive a round trip', () {
    for (final size in [0, 1, _chunk - 1, _chunk, _chunk + 1, 3 * _chunk]) {
      final data = _data(size);
      final sealed = SealedStream.seal(data, key);
      expect(SealedStream.unseal(sealed, key), data, reason: '$size');
    }
  });

  // SealedStreamTest.kt expects the same digest, so both write the same bytes.
  test('writes the format the Android side reads', () {
    final sealed = SealedStream.seal(_data(150000), key);
    expect(sealed, hasLength(150000 + 3 * 16));
    expect(
      [
        for (final byte in const DartSha256().hashSync(sealed).bytes)
          byte.toRadixString(16).padLeft(2, '0'),
      ].join(),
      '699fbe12805de86e7ba20ad4d138dc9cf1c684446bc4c317b120e2cff17baf66',
    );
  });

  group('refuses', () {
    final sealed = SealedStream.seal(_data(3 * _chunk + 10), key);
    Uint8List chunk(int index) => Uint8List.sublistView(
          sealed,
          index * _sealedChunk,
          index < 3 ? (index + 1) * _sealedChunk : null,
        );
    Uint8List join(List<int> chunks) =>
        Uint8List.fromList([for (final i in chunks) ...chunk(i)]);

    test('nothing when it is whole', () {
      expect(SealedStream.unseal(join([0, 1, 2, 3]), key), hasLength(196618));
    });
    test('another key', () {
      expect(() => SealedStream.unseal(sealed, Uint8List(32)), damaged());
    });
    test('a changed byte', () {
      final changed = Uint8List.fromList(sealed)..[_sealedChunk + 5] ^= 1;
      expect(() => SealedStream.unseal(changed, key), damaged());
    });
    test('chunks in another order', () {
      expect(() => SealedStream.unseal(join([1, 0, 2, 3]), key), damaged());
    });
    test('a missing chunk', () {
      expect(() => SealedStream.unseal(join([0, 2, 3]), key), damaged());
    });
    test('a repeated chunk', () {
      expect(() => SealedStream.unseal(join([0, 1, 1, 2, 3]), key), damaged());
    });
    test('an end that is missing, on a chunk boundary or not', () {
      for (final length in [0, 5, _sealedChunk, 2 * _sealedChunk + 100]) {
        final cut = Uint8List.sublistView(sealed, 0, length);
        expect(() => SealedStream.unseal(cut, key), damaged());
      }
    });
    test('anything after the end', () {
      final longer = Uint8List.fromList([...sealed, 0]);
      expect(() => SealedStream.unseal(longer, key), damaged());
    });
  });

  test('a 200 MB file goes through without filling memory', () async {
    final dir = Directory.systemTemp.createTempSync('reflect_large');
    addTearDown(() => dir.deleteSync(recursive: true));
    const megabytes = 200;
    final plain = File('${dir.path}/plain');
    final block = _data(1 << 20);
    final out = plain.openSync(mode: FileMode.write);
    for (var i = 0; i < megabytes; i++) {
      out.writeFromSync(block);
    }
    out.closeSync();

    final sealed = File('${dir.path}/sealed');
    final opened = File('${dir.path}/opened');
    final before = ProcessInfo.maxRss;
    final time = Stopwatch()..start();
    expect(SealedStream.sealFile(plain, sealed, key), megabytes << 20);
    final sealedIn = time.elapsedMilliseconds;
    SealedStream.unsealFile(sealed, opened, key);
    final grownBy = (ProcessInfo.maxRss - before) >> 20;
    // ignore: avoid_print
    print('200 MB: sealed in $sealedIn ms, opened in '
        '${time.elapsedMilliseconds - sealedIn} ms, peak memory +$grownBy MB');
    expect(grownBy, lessThan(100));
    final result = opened.openSync();
    addTearDown(result.closeSync);
    for (var i = 0; i < megabytes; i++) {
      expect(listEquals(result.readSync(1 << 20), block), isTrue);
    }
    expect(result.readSync(1), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
