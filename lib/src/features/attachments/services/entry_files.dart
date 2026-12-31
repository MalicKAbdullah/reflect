import 'dart:convert';
import 'dart:io';

import 'package:reflect/src/core/interfaces/documents.dart';
import 'package:reflect/src/core/interfaces/file_cipher.dart';
import 'package:reflect/src/core/security/file_sharer.dart';
import 'package:reflect/src/core/security/foreground_work.dart';
import 'package:reflect/src/core/security/handoff_cache.dart';
import 'package:reflect/src/core/security/sealed_stream.dart';
import 'package:reflect/src/core/security/system_handoff.dart';
import 'package:reflect/src/features/attachments/data/entry_file_store.dart';
import 'package:reflect/src/features/attachments/models/entry_file.dart';
import 'package:uuid/uuid.dart';

/// Files of any type attached to entries.
///
/// Each is encrypted under a key of its own (see [EntryFile.key]) and never
/// held in memory as a whole. Reading one that is missing or changed throws
/// [DamagedFileException].
final class EntryFiles {
  EntryFiles({
    required EntryFileStore store,
    required IFileCipher cipher,
    required IDocuments documents,
    required HandoffCache cache,
    required FileSharer sharer,
    required ForegroundWork work,
  })  : _store = store,
        _cipher = cipher,
        _documents = documents,
        _cache = cache,
        _sharer = sharer,
        _work = work;

  final EntryFileStore _store;
  final IFileCipher _cipher;
  final IDocuments _documents;
  final HandoffCache _cache;
  final FileSharer _sharer;
  final ForegroundWork _work;

  static const Uuid _uuid = Uuid();

  /// Files no entry or draft can refer to yet.
  final Set<String> _adding = {};

  bool get canSave => _documents.canCreate;

  Future<List<PickedDocument>> pick() => SystemHandoff.run(_documents.pick);

  Future<EntryFile> add(PickedDocument picked) async {
    final id = _uuid.v4();
    final key = SealedStream.newKey();
    _adding.add(id);
    try {
      final part = await _store.part(id);
      final size = await _work.run(
        () => _cipher.seal(from: picked.uri, to: part, key: key),
      );
      await part.rename((await _store.file(id)).path);
      if (picked.uri.isScheme('file')) {
        // The picker's own copy is not encrypted, so it does not stay.
        await File.fromUri(picked.uri).delete();
      }
      return EntryFile(
        id: id,
        name: picked.name,
        type: picked.type,
        size: size,
        key: base64Encode(key),
      );
    } catch (_) {
      await _store.delete(id);
      rethrow;
    } finally {
      _adding.remove(id);
    }
  }

  /// Shows the file in another app. Completes once the user is back, with the
  /// unencrypted copy gone. Throws [NoAppException].
  Future<void> open(EntryFile file) => _cache.lend((folder) async {
        final copy = File('${folder.path}${Platform.pathSeparator}opened');
        await _decrypt(file, copy.uri);
        await SystemHandoff.run(
          () => _documents.open(copy, name: file.name, type: file.type),
        );
      });

  Future<void> share(EntryFile file) => _sharer.share(
        name: file.name,
        type: file.type,
        subject: file.name,
        prepare: (copy) async {
          await _decrypt(file, copy.uri);
          return true;
        },
      );

  /// Saves a copy where the user chooses. False when they cancel.
  Future<bool> save(EntryFile file) async {
    final target = await SystemHandoff.run(
      () => _documents.create(name: file.name, type: file.type),
    );
    if (target == null) return false;
    try {
      await _decrypt(file, target);
    } catch (_) {
      await _documents.discard(target);
      rethrow;
    }
    return true;
  }

  Future<void> _decrypt(EntryFile file, Uri to) => _work.run(
        () async => _cipher.unseal(
          from: await sealed(file),
          to: to,
          key: file.keyBytes,
        ),
      );

  /// The encrypted file on disk.
  Future<File> sealed(EntryFile file) async {
    final sealed = await _store.file(file.id);
    if (!await sealed.exists()) throw const DamagedFileException();
    return sealed;
  }

  /// Whether the encrypted [sealed] is all of [file], unchanged.
  Future<bool> isWhole(EntryFile file, File sealed) async {
    try {
      await _cipher.unseal(from: sealed, to: null, key: file.keyBytes);
      return true;
    } on DamagedFileException {
      return false;
    }
  }

  /// Takes over the encrypted [sealed] as the contents of [id].
  Future<void> restore(String id, File sealed) async =>
      sealed.rename((await _store.file(id)).path);

  Future<void> delete(Iterable<String> ids) async {
    for (final id in ids) {
      await _store.delete(id);
    }
  }

  /// Ids of the files on disk, unfinished ones included, but not those being
  /// added right now.
  Future<Set<String>> stored() async =>
      (await _store.list()).difference(_adding);

  Future<void> eraseAll() => _store.deleteAll();
}
