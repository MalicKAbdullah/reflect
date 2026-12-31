import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

/// The encrypted data was changed, cut short or is not there.
final class DamagedFileException implements Exception {
  const DamagedFileException();
}

/// Encrypts data of any length while holding one chunk of it in memory.
///
/// The STREAM construction (Hoang, Reyhanitabar, Rogaway and Vizár, 2015), as
/// the age file format uses it: the data is split into chunks of 64 KiB, each
/// encrypted with AES-256-GCM. The 12-byte nonce is the chunk's number (11
/// bytes, big-endian) and a byte that is 1 for the last chunk, so a chunk that
/// was moved, dropped or added fails to authenticate, and so does an end that
/// is missing.
///
/// Nonces repeat between streams, so a key encrypts one stream, once.
///
/// `SealedStream.kt` reads and writes the same bytes.
abstract final class SealedStream {
  static const int keyBytes = 32;
  static const int _chunkBytes = 64 * 1024;
  static const int _tagBytes = 16;

  static final DartAesGcm _aesGcm = DartAesGcm.with256bits();

  static Uint8List newKey() {
    final random = Random.secure();
    return Uint8List.fromList(
      List.generate(keyBytes, (_) => random.nextInt(256)),
    );
  }

  /// Returns the size of the plaintext. Blocks: for a background isolate.
  static int sealFile(File from, File to, Uint8List key) {
    var size = 0;
    _files(from, to, (source, write) {
      size = _seal(source, write, key);
    });
    return size;
  }

  /// Checks the whole of [from] and writes the plaintext, unless [to] is null.
  /// Throws [DamagedFileException]; what [to] holds then is incomplete.
  /// Blocks: for a background isolate.
  static void unsealFile(File from, File? to, Uint8List key) =>
      _files(from, to, (source, write) => _unseal(source, write, key));

  static Uint8List seal(Uint8List data, Uint8List key) {
    final out = BytesBuilder(copy: false);
    _seal(_slices(data), out.add, key);
    return out.takeBytes();
  }

  static Uint8List unseal(Uint8List data, Uint8List key) {
    final out = BytesBuilder(copy: false);
    _unseal(_slices(data), out.add, key);
    return out.takeBytes();
  }

  static int _seal(_Read read, _Write write, Uint8List key) {
    final secretKey = SecretKeyData(key);
    var size = 0;
    _chunks(read, _chunkBytes, (chunk, nonce) {
      final box =
          _aesGcm.encryptSync(chunk, secretKeyData: secretKey, nonce: nonce);
      write(box.cipherText);
      write(box.mac.bytes);
      size += chunk.length;
    });
    return size;
  }

  static void _unseal(_Read read, _Write write, Uint8List key) {
    final secretKey = SecretKeyData(key);
    _chunks(read, _chunkBytes + _tagBytes, (chunk, nonce) {
      final end = chunk.length - _tagBytes;
      if (end < 0) throw const DamagedFileException();
      final box = SecretBox(
        Uint8List.sublistView(chunk, 0, end),
        nonce: nonce,
        mac: Mac(Uint8List.sublistView(chunk, end)),
      );
      final List<int> plain;
      try {
        plain = _aesGcm.decryptSync(box, secretKeyData: secretKey);
      } on SecretBoxAuthenticationError {
        throw const DamagedFileException();
      }
      write(plain);
    });
  }

  /// Reads one chunk ahead, because the last one is marked as such.
  static void _chunks(
    _Read read,
    int size,
    void Function(Uint8List chunk, Uint8List nonce) use,
  ) {
    var chunk = read(size);
    for (var index = 0;; index++) {
      final next = chunk.length == size ? read(size) : Uint8List(0);
      final nonce = Uint8List(12);
      ByteData.sublistView(nonce)
        ..setUint64(3, index)
        ..setUint8(11, next.isEmpty ? 1 : 0);
      use(chunk, nonce);
      if (next.isEmpty) return;
      chunk = next;
    }
  }

  static void _files(
    File from,
    File? to,
    void Function(_Read read, _Write write) use,
  ) {
    final source = from.openSync();
    try {
      final target = to?.openSync(mode: FileMode.write);
      try {
        use(source.readSync, (bytes) => target?.writeFromSync(bytes));
        target?.flushSync();
      } finally {
        target?.closeSync();
      }
    } finally {
      source.closeSync();
    }
  }

  static _Read _slices(Uint8List data) {
    var at = 0;
    return (count) {
      final from = at;
      at = min(at + count, data.length);
      return Uint8List.sublistView(data, from, at);
    };
  }
}

/// Returns fewer bytes than asked for only at the end of the data.
typedef _Read = Uint8List Function(int count);
typedef _Write = void Function(List<int> bytes);
