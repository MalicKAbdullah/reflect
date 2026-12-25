import 'dart:io';
import 'dart:typed_data';

/// The app's cache directory, where files stand while another app hands them
/// over or takes them: picked photos, shared files and the copies plugins make
/// of both. Many of them are not encrypted, so none may stay.
final class HandoffCache {
  const HandoffCache(this._directory);

  final Future<Directory> Function() _directory;

  Future<File> write(String name, Uint8List bytes) async {
    final directory = await _directory();
    final file = File('${directory.path}${Platform.pathSeparator}$name');
    return file.writeAsBytes(bytes, flush: true);
  }

  /// Deletes everything but [keep], a file still to be read.
  Future<void> clear({String? keep}) async {
    final directory = await _directory();
    if (!await directory.exists()) return;
    await for (final item in directory.list()) {
      if (item.path != keep) await item.delete(recursive: true);
    }
  }
}
