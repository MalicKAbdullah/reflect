import 'dart:io';

import 'package:reflect/src/core/interfaces/attachment_store.dart';

/// Where the encrypted contents of attached files are: one `<id>.bin` each,
/// and `<id>.part` while it is being written.
final class EntryFileStore {
  const EntryFileStore(this._directory);

  final Future<Directory> Function() _directory;

  static const String _whole = '.bin';
  static const String _part = '.part';

  Future<File> file(String id) => _file(id, _whole);

  Future<File> part(String id) => _file(id, _part);

  Future<File> _file(String id, String extension) async {
    if (!isAttachmentId(id)) {
      throw ArgumentError.value(id, 'id', 'invalid attachment id');
    }
    final directory = await (await _directory()).create(recursive: true);
    return File('${directory.path}${Platform.pathSeparator}$id$extension');
  }

  /// Every file here, unfinished ones included.
  Future<Set<String>> list() async {
    final directory = await _directory();
    if (!await directory.exists()) return const {};
    return {
      await for (final item in directory.list())
        item.uri.pathSegments.last.split('.').first,
    };
  }

  Future<void> delete(String id) async {
    for (final file in [await this.file(id), await part(id)]) {
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> deleteAll() async {
    final directory = await _directory();
    if (await directory.exists()) await directory.delete(recursive: true);
  }
}
