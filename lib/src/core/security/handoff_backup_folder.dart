import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:core_backup/core_backup.dart';
import 'package:path_provider/path_provider.dart';
import 'package:reflect/src/core/security/handoff_cache.dart';
import 'package:reflect/src/core/security/system_handoff.dart';
import 'package:saf_stream/saf_stream.dart';

/// Copies [file] into the folder as [name], over a file of that name.
typedef CopyIntoFolder = Future<void> Function(
  File file, {
  required String folderUri,
  required String name,
});

/// A backup folder whose system picker does not lock the journal.
///
/// core_backup passes a backup from its producer to its folder as bytes in
/// memory, and one with files in it can be larger than memory. So the producer
/// writes a file in a folder borrowed from the [HandoffCache], and what goes
/// through core_backup is [reference] to it.
final class HandoffBackupFolder implements IBackupFolder {
  const HandoffBackupFolder(
    this._folder, {
    required HandoffCache cache,
    required CopyIntoFolder copy,
  })  : _cache = cache,
        _copy = copy;

  final IBackupFolder _folder;
  final HandoffCache _cache;
  final CopyIntoFolder _copy;

  static Uint8List reference(File backup) => utf8.encode(backup.path);

  @override
  Future<BackupFolderSelection?> pickFolder() =>
      SystemHandoff.run(_folder.pickFolder);

  @override
  Future<void> writeFile({
    required String folderUri,
    required String fileName,
    required Uint8List bytes,
  }) async {
    final backup = File(utf8.decode(bytes));
    try {
      await _copy(backup, folderUri: folderUri, name: fileName);
    } finally {
      await _cache.giveBack(backup.parent);
    }
  }
}

Future<void> copyIntoSafFolder(
  File file, {
  required String folderUri,
  required String name,
}) =>
    SafStream().pasteLocalFile(
      file.path,
      folderUri,
      name,
      'application/octet-stream',
      overwrite: true,
    );

/// The folder [AppDocumentsBackupFolder] picks.
Future<void> copyIntoAppDocuments(
  File file, {
  required String folderUri,
  required String name,
}) async {
  final documents = await getApplicationDocumentsDirectory();
  final folder = await Directory(
    '${documents.path}${Platform.pathSeparator}Backups',
  ).create(recursive: true);
  final target = '${folder.path}${Platform.pathSeparator}$name';
  final part = await file.copy('$target.tmp');
  await part.rename(target);
}
