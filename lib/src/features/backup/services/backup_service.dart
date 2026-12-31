import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:core_crypto/core_crypto.dart';
import 'package:reflect/src/core/clock.dart';
import 'package:reflect/src/core/interfaces/attachment_store.dart';
import 'package:reflect/src/core/interfaces/key_derivation.dart';
import 'package:reflect/src/core/security/sealed_stream.dart';
import 'package:reflect/src/features/attachments/models/entry_file.dart';
import 'package:reflect/src/features/attachments/services/entry_files.dart';
import 'package:reflect/src/features/attachments/services/photo_cipher.dart';
import 'package:reflect/src/features/backup/services/backup_file.dart';
import 'package:reflect/src/features/entries/models/journal_entry.dart';

/// Why a backup could not be read.
enum BackupError { invalidFormat, unsupportedVersion, wrongPassphrase }

final class BackupException implements Exception {
  const BackupException(this.error);

  final BackupError error;

  @override
  String toString() => 'BackupException($error)';
}

/// A backup that was read and checked, with nothing of it in the journal yet.
final class OpenedBackup {
  const OpenedBackup({
    required this.entries,
    this.photos = const {},
    this.files = const {},
    this.unreadable = 0,
  });

  final List<JournalEntry> entries;

  /// Photo id to a file with the photo as the attachment store keeps it,
  /// encrypted under the session key.
  final Map<String, File> photos;

  /// Attached file id to its encrypted contents.
  final Map<String, File> files;

  /// How many photos and files the entries have that are missing or damaged in
  /// the backup.
  final int unreadable;
}

typedef _Unpacked = ({
  List<JournalEntry> entries,
  Map<String, File> photos,
  Map<String, File> files,
});

/// Encrypted `.rfbackup` export/import.
///
/// The file starts with `{formatVersion, app, appVersion, createdAt,
/// entryCount, photoCount, fileCount, salt, nonce, ciphertext}`, where the
/// ciphertext is a JSON document encrypted with AES-GCM under an Argon2id key
/// derived from a separate backup passphrase (independent of the PIN). The
/// document holds the entries and the key of every photo and file. Those
/// follow (see [BackupFile]), each a [SealedStream], so that a backup of any
/// size is written and read a piece at a time and damage to one of them leaves
/// the rest readable.
///
/// Formats 1 (entries only) and 2 (photos inside the document) still import.
final class BackupService {
  const BackupService({
    required IKeyDerivation keyDerivation,
    required CipherService cipher,
    required IAttachmentStore photos,
    required EntryFiles files,
    required Future<String> Function() appVersion,
    required Clock clock,
  })  : _kdf = keyDerivation,
        _cipher = cipher,
        _photos = photos,
        _files = files,
        _appVersion = appVersion,
        _clock = clock;

  final IKeyDerivation _kdf;
  final CipherService _cipher;
  final IAttachmentStore _photos;
  final EntryFiles _files;
  final Future<String> Function() _appVersion;
  final Clock _clock;

  static const int formatVersion = 3;
  static const String fileExtension = 'rfbackup';
  static const String mimeType = 'application/octet-stream';
  static const int minPassphraseLength = 8;

  /// Files past this size get a heads-up in the export UI (sharing very
  /// large files is flaky on some platforms).
  static const int largeBackupBytes = 25 * 1024 * 1024;

  /// Writes [entries] with their photos and files to [to], encrypted under
  /// [passphrase]. [dataKey] is the session's. Returns how many photos and
  /// files are not in the backup because they are missing or damaged.
  Future<int> export({
    required List<JournalEntry> entries,
    required String passphrase,
    required Uint8List dataKey,
    required File to,
  }) async {
    // The session's own key is zeroed as soon as it locks.
    final photoDataKey = Uint8List.fromList(dataKey);
    final photoKeys = {
      for (final entry in entries)
        for (final id in entry.photoIds) id: SealedStream.newKey(),
    };
    final files = {
      for (final entry in entries)
        for (final file in entry.files) file.id: file,
    };
    final salt = await _cipher.generateSalt();
    final key = await _kdf.deriveKey(pin: passphrase, salt: salt);
    try {
      await _writeHead(
        to,
        {
          'formatVersion': formatVersion,
          'app': 'reflect',
          'appVersion': await _appVersion(),
          'createdAt': _clock.now().toIso8601String(),
          'entryCount': entries.length,
          'photoCount': photoKeys.length,
          'fileCount': files.length,
        },
        entries,
        photoKeys,
        key,
        salt,
      );
      var unreadable = 0;
      for (final MapEntry(key: id, value: photoKey) in photoKeys.entries) {
        final stored = await _photos.read(id);
        final added = stored != null &&
            await _addPhoto(to, id, stored, photoDataKey, photoKey);
        if (!added) unreadable++;
      }
      for (final file in files.values) {
        if (!await _addFile(to, file)) unreadable++;
      }
      await _writeEnd(to);
      return unreadable;
    } finally {
      key.fillRange(0, key.length, 0);
      photoDataKey.fillRange(0, photoDataKey.length, 0);
    }
  }

  Future<bool> _addFile(File to, EntryFile file) async {
    final File sealed;
    try {
      sealed = await _files.sealed(file);
    } on DamagedFileException {
      return false;
    }
    if (!await _files.isWhole(file, sealed)) return false;
    await _copyIn(to, file.id, sealed);
    return true;
  }

  // The isolate bodies are static, so that nothing but their arguments is sent.

  static Future<void> _writeHead(
    File to,
    Map<String, dynamic> head,
    List<JournalEntry> entries,
    Map<String, Uint8List> photoKeys,
    Uint8List key,
    Uint8List salt,
  ) =>
      Isolate.run(() async {
        final payload = await const CipherService().encrypt(
          plaintext: jsonEncode({
            'entries': [for (final entry in entries) entry.toJson()],
            'photoKeys': photoKeys
                .map((id, photoKey) => MapEntry(id, base64Encode(photoKey))),
          }),
          keyBytes: key,
          salt: salt,
        );
        BackupFile.writeHead(to, {
          ...head,
          'salt': base64Encode(salt),
          'nonce': base64Encode(payload.nonce),
          'ciphertext': base64Encode(payload.ciphertext),
        });
      });

  static Future<bool> _addPhoto(
    File to,
    String id,
    Uint8List stored,
    Uint8List dataKey,
    Uint8List photoKey,
  ) =>
      Isolate.run(() async {
        final jpeg = await const PhotoCipher().decrypt(stored, dataKey);
        if (jpeg == null) return false;
        BackupFile.addBytes(to, id, SealedStream.seal(jpeg, photoKey));
        return true;
      });

  static Future<void> _copyIn(File to, String id, File sealed) =>
      Isolate.run(() => BackupFile.addFile(to, id, sealed));

  static Future<void> _writeEnd(File to) =>
      Isolate.run(() => BackupFile.writeEnd(to));

  /// Reads and checks a backup of any supported format. Its photos and files
  /// are unpacked, still encrypted, into the folder [unpackTo]; [dataKey] and
  /// [dataSalt] are the session's. Throws [BackupException] on a malformed
  /// file, unsupported version, or wrong passphrase.
  Future<OpenedBackup> open({
    required File backup,
    required String passphrase,
    required Directory unpackTo,
    required Uint8List dataKey,
    required Uint8List dataSalt,
  }) async {
    // The session's own key is zeroed as soon as it locks.
    final photoDataKey = Uint8List.fromList(dataKey);
    final head = await _readHead(backup);
    final version = head['formatVersion'];
    if (version is! int || version > formatVersion) {
      throw const BackupException(BackupError.unsupportedVersion);
    }
    final EncryptedPayload payload;
    try {
      payload = EncryptedPayload(
        salt: base64Decode(head['salt'] as String),
        nonce: base64Decode(head['nonce'] as String),
        ciphertext: base64Decode(head['ciphertext'] as String),
      );
    } catch (_) {
      throw const BackupException(BackupError.invalidFormat);
    }

    final key = await _kdf.deriveKey(pin: passphrase, salt: payload.salt);
    final _Unpacked unpacked;
    try {
      unpacked =
          await _unpack(backup, payload, key, unpackTo, photoDataKey, dataSalt);
    } finally {
      key.fillRange(0, key.length, 0);
      photoDataKey.fillRange(0, photoDataKey.length, 0);
    }

    final described = {
      for (final entry in unpacked.entries)
        for (final file in entry.files) file.id: file,
    };
    final files = {
      for (final MapEntry(key: id, value: sealed) in unpacked.files.entries)
        if (await _files.isWhole(described[id]!, sealed)) id: sealed,
    };
    final photoIds = {
      for (final entry in unpacked.entries) ...entry.photoIds,
    };
    return OpenedBackup(
      entries: unpacked.entries,
      photos: unpacked.photos,
      files: files,
      unreadable: photoIds.length -
          unpacked.photos.length +
          described.length -
          files.length,
    );
  }

  static Future<Map<String, dynamic>> _readHead(File backup) => Isolate.run(() {
        try {
          return BackupFile.readHead(backup);
        } catch (_) {
          throw const BackupException(BackupError.invalidFormat);
        }
      });

  static Future<_Unpacked> _unpack(
    File backup,
    EncryptedPayload payload,
    Uint8List key,
    Directory to,
    Uint8List dataKey,
    Uint8List dataSalt,
  ) =>
      Isolate.run(() async {
        final String plaintext;
        try {
          plaintext = await const CipherService()
              .decrypt(payload: payload, keyBytes: key);
        } catch (_) {
          // AES-GCM authentication failed: wrong passphrase (or tampered file).
          throw const BackupException(BackupError.wrongPassphrase);
        }

        final Map<String, dynamic> document;
        final List<JournalEntry> entries;
        try {
          document = jsonDecode(plaintext) as Map<String, dynamic>;
          entries = [
            for (final entry in document['entries'] as List<dynamic>)
              JournalEntry.fromJson(entry as Map<String, dynamic>),
          ];
        } catch (_) {
          throw const BackupException(BackupError.invalidFormat);
        }
        final photoIds = {for (final entry in entries) ...entry.photoIds};
        final fileIds = {
          for (final entry in entries)
            for (final file in entry.files) file.id,
        };
        if (![...photoIds, ...fileIds].every(isAttachmentId)) {
          throw const BackupException(BackupError.invalidFormat);
        }

        // Format 2 keeps photos in the document, 1 has none.
        final inDocument =
            document['attachments'] as Map<String, dynamic>? ?? const {};
        final photoKeys =
            document['photoKeys'] as Map<String, dynamic>? ?? const {};
        final unpacked = <String, File>{};
        BackupFile.readAttachments(backup, (id, data) {
          if (!photoIds.contains(id) && !fileIds.contains(id)) return;
          unpacked
              .putIfAbsent(id, () => File('${to.path}/$id'))
              .writeAsBytesSync(data, mode: FileMode.append);
        });

        final photos = <String, File>{};
        for (final id in photoIds) {
          final jpeg = inDocument.containsKey(id)
              ? base64Decode(inDocument[id] as String)
              : _unseal(unpacked[id], photoKeys[id]);
          if (jpeg == null) continue;
          final stored =
              await const PhotoCipher().encrypt(jpeg, dataKey, dataSalt);
          photos[id] = File('${to.path}/$id')..writeAsBytesSync(stored);
        }
        return (
          entries: entries,
          photos: photos,
          files: {
            for (final id in fileIds)
              if (unpacked[id] case final sealed?) id: sealed,
          },
        );
      });

  static Uint8List? _unseal(File? sealed, Object? key) {
    if (sealed == null || key is! String) return null;
    try {
      return SealedStream.unseal(sealed.readAsBytesSync(), base64Decode(key));
    } on DamagedFileException {
      return null;
    }
  }

  /// Merges [imported] into [existing] by id: entries with a new id are
  /// added, clashes keep whichever side has the newer `updatedAt`.
  /// Returns a fresh list sorted newest-created first.
  static List<JournalEntry> merge(
    List<JournalEntry> existing,
    List<JournalEntry> imported,
  ) {
    final byId = {for (final e in existing) e.id: e};
    for (final candidate in imported) {
      final current = byId[candidate.id];
      if (current == null || candidate.updatedAt.isAfter(current.updatedAt)) {
        byId[candidate.id] = candidate;
      }
    }
    return byId.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  static String suggestedFileName(DateTime now) {
    String two(int n) => n.toString().padLeft(2, '0');
    return 'reflect-${now.year}-${two(now.month)}-${two(now.day)}'
        '.$fileExtension';
  }
}
