import 'dart:typed_data';

import 'package:core_backup/core_backup.dart';
import 'package:reflect/src/core/security/system_handoff.dart';

/// A backup folder whose system picker does not lock the journal.
final class HandoffBackupFolder implements IBackupFolder {
  const HandoffBackupFolder(this._folder);

  final IBackupFolder _folder;

  @override
  Future<BackupFolderSelection?> pickFolder() =>
      SystemHandoff.run(_folder.pickFolder);

  @override
  Future<void> writeFile({
    required String folderUri,
    required String fileName,
    required Uint8List bytes,
  }) =>
      _folder.writeFile(
        folderUri: folderUri,
        fileName: fileName,
        bytes: bytes,
      );
}
