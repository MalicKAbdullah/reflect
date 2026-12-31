import 'dart:convert';
import 'dart:typed_data';

import 'package:core_crypto/core_crypto.dart';

/// The bytes a photo is stored as: its JPEG, encrypted under the session key.
final class PhotoCipher {
  const PhotoCipher([this._cipher = const CipherService()]);

  final CipherService _cipher;

  Future<Uint8List> encrypt(Uint8List jpeg, Uint8List key, Uint8List salt) =>
      _cipher
          .encrypt(plaintext: base64Encode(jpeg), keyBytes: key, salt: salt)
          .then((payload) => payload.toBytes());

  /// Null when [key] cannot authenticate [stored]: another key, or damage.
  Future<Uint8List?> decrypt(Uint8List stored, Uint8List key) async {
    try {
      final base64 = await _cipher.decrypt(
        payload: EncryptedPayload.fromBytes(stored),
        keyBytes: key,
      );
      return Uint8List.fromList(base64Decode(base64));
    } catch (_) {
      return null;
    }
  }
}
