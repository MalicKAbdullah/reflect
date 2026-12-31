import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:reflect/src/core/security/sealed_stream.dart';

/// Encrypts whole files as a [SealedStream], off the UI isolate. A file that
/// could only be written in part is left for the caller to delete.
abstract interface class IFileCipher {
  /// Encrypts [from] into the file [to] with [key], which must be new. Returns
  /// the size of the plaintext.
  Future<int> seal({
    required Uri from,
    required File to,
    required Uint8List key,
  });

  /// Decrypts the file [from] into [to]; with no [to] it only checks that the
  /// file is whole. Throws [DamagedFileException].
  Future<void> unseal({
    required File from,
    required Uri? to,
    required Uint8List key,
  });
}

/// Pure Dart, for platforms without [AndroidFileCipher]. Reads and writes
/// `file:` addresses only.
final class DartFileCipher implements IFileCipher {
  const DartFileCipher();

  @override
  Future<int> seal({
    required Uri from,
    required File to,
    required Uint8List key,
  }) =>
      Isolate.run(() => SealedStream.sealFile(File.fromUri(from), to, key));

  @override
  Future<void> unseal({
    required File from,
    required Uri? to,
    required Uint8List key,
  }) =>
      Isolate.run(
        () => SealedStream.unsealFile(
          from,
          to == null ? null : File.fromUri(to),
          key,
        ),
      );
}

/// `FileCipher.kt`: the phone's own AES, which has hardware support, and
/// direct access to the `content:` addresses of other apps' files, so none of
/// them is copied unencrypted first.
final class AndroidFileCipher implements IFileCipher {
  const AndroidFileCipher();

  static const MethodChannel _channel = MethodChannel('reflect/file_cipher');

  @override
  Future<int> seal({
    required Uri from,
    required File to,
    required Uint8List key,
  }) async =>
      (await _channel.invokeMethod<int>('seal', {
        'from': '$from',
        'to': to.path,
        'key': key,
      }))!;

  @override
  Future<void> unseal({
    required File from,
    required Uri? to,
    required Uint8List key,
  }) async {
    try {
      await _channel.invokeMethod<void>('unseal', {
        'from': from.path,
        'to': to?.toString(),
        'key': key,
      });
    } on PlatformException catch (e) {
      if (e.code == 'damaged') throw const DamagedFileException();
      rethrow;
    }
  }
}
