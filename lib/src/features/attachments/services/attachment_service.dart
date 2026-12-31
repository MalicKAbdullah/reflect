import 'dart:io';
import 'dart:typed_data';

import 'package:core_crypto/core_crypto.dart';
import 'package:reflect/src/core/interfaces/attachment_store.dart';
import 'package:reflect/src/features/attachments/services/photo_cipher.dart';
import 'package:reflect/src/features/attachments/services/photo_codec.dart';
import 'package:reflect/src/features/attachments/services/photo_lru_cache.dart';
import 'package:uuid/uuid.dart';

/// Encrypted photo attachments.
///
/// Every photo is downscaled (in an isolate), encrypted with AES-GCM under
/// the session data key, and written as its own file via [IAttachmentStore].
/// Decryption happens on demand into a small LRU cache that the session
/// notifier clears the moment the app locks — plaintext photo bytes exist
/// only in memory, only while unlocked.
final class AttachmentService {
  AttachmentService({
    required IAttachmentStore store,
    required CipherService cipher,
    PhotoLruCache? cache,
  })  : _store = store,
        _cipher = PhotoCipher(cipher),
        cache = cache ?? PhotoLruCache();

  final IAttachmentStore _store;
  final PhotoCipher _cipher;
  final PhotoLruCache cache;

  static const Uuid _uuid = Uuid();

  /// Downscales, encrypts and stores a freshly picked photo. Returns the new
  /// attachment id, or null when [original] is not a decodable image.
  Future<String?> importPhoto({
    required Uint8List original,
    required Uint8List key,
    required Uint8List salt,
  }) async {
    final jpeg = await PhotoCodec.prepare(original);
    if (jpeg == null) return null;
    final id = _uuid.v4();
    await _writeEncrypted(id, jpeg, key, salt);
    cache.put(id, jpeg);
    return id;
  }

  /// Like [importPhoto] for a photo the picker or camera copied into the
  /// app's cache. The copy is not encrypted, so it does not stay.
  Future<String?> importPicked(
    File copy, {
    required Uint8List key,
    required Uint8List salt,
  }) async {
    final original = await copy.readAsBytes();
    await copy.delete();
    return importPhoto(original: original, key: key, salt: salt);
  }

  /// Decrypts the photo for [id] (cache-first). Returns null when the file
  /// is missing or the key cannot authenticate it.
  Future<Uint8List?> loadPhoto({
    required String id,
    required Uint8List key,
  }) async {
    final hit = cache.get(id);
    if (hit != null) return hit;

    final raw = await _store.read(id);
    if (raw == null) return null;
    final bytes = await _cipher.decrypt(raw, key);
    if (bytes != null) cache.put(id, bytes);
    return bytes;
  }

  Future<void> deletePhoto(String id) async {
    cache.evict(id);
    await _store.delete(id);
  }

  Future<void> deletePhotos(Iterable<String> ids) async {
    for (final id in ids) {
      await deletePhoto(id);
    }
  }

  /// Stores a photo from a backup that is already encrypted under the session
  /// key.
  Future<void> restore(String id, File encrypted) async {
    cache.evict(id);
    await _store.write(id, await encrypted.readAsBytes());
  }

  /// Re-encrypts every stored photo from [oldKey] to [newKey] after the data
  /// key changes (PIN change, recovery reset). A photo [oldKey] cannot
  /// authenticate is left as it is.
  Future<void> rekey({
    required Uint8List oldKey,
    required Uint8List newKey,
    required Uint8List newSalt,
  }) async {
    clearCache();
    for (final id in await _store.list()) {
      final bytes = await loadPhoto(id: id, key: oldKey);
      if (bytes == null) continue;
      await _writeEncrypted(id, bytes, newKey, newSalt);
    }
    clearCache();
  }

  /// Deletes stored attachments that no entry references any more.
  Future<void> sweepOrphans(Set<String> referencedIds) async {
    for (final id in await _store.list()) {
      if (!referencedIds.contains(id)) {
        await deletePhoto(id);
      }
    }
  }

  /// Zeroes and empties the plaintext cache. Called whenever the session
  /// locks so photos are unreadable while locked.
  void clearCache() => cache.clear();

  /// Deletes every attachment file and the cache (part of erase-all).
  Future<void> eraseAll() async {
    clearCache();
    await _store.deleteAll();
  }

  Future<void> _writeEncrypted(
    String id,
    Uint8List jpeg,
    Uint8List key,
    Uint8List salt,
  ) async {
    await _store.write(id, await _cipher.encrypt(jpeg, key, salt));
  }
}
