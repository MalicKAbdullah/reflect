import 'dart:io';

import 'package:uuid/uuid.dart';

/// The app's cache directory, where files stand while another app hands them
/// over or takes them: picked photos, opened and shared files and the copies
/// plugins make of both. Many of them are not encrypted, so none may stay.
final class HandoffCache {
  HandoffCache(this._directory);

  final Future<Directory> Function() _directory;

  static const Uuid _uuid = Uuid();
  static const String _lentPrefix = 'lent-';

  /// Folders in use, which [clear] leaves alone.
  final Set<String> _lent = {};

  /// Gives [use] a folder of its own and deletes it afterwards.
  Future<T> lend<T>(Future<T> Function(Directory folder) use) async {
    final folder = await borrow();
    try {
      return await use(folder);
    } finally {
      await giveBack(folder);
    }
  }

  /// A folder of its own for work that ends elsewhere, with [giveBack].
  Future<Directory> borrow() async {
    final root = await _directory();
    final folder = Directory(
      '${root.path}${Platform.pathSeparator}$_lentPrefix${_uuid.v4()}',
    );
    _lent.add(folder.path);
    return folder.create(recursive: true);
  }

  Future<void> giveBack(Directory folder) async {
    _lent.remove(folder.path);
    // Android may empty the cache directory itself when storage runs low.
    if (await folder.exists()) await folder.delete(recursive: true);
  }

  /// Deletes everything but the folders in use and [keep], a file still to be
  /// read.
  Future<void> clear({String? keep}) =>
      _delete((path) => path != keep && !_lent.contains(path));

  /// Deletes the folders an earlier run of the app was stopped with.
  Future<void> clearAbandoned() => _delete(
        (path) =>
            path.split(Platform.pathSeparator).last.startsWith(_lentPrefix) &&
            !_lent.contains(path),
      );

  Future<void> _delete(bool Function(String path) test) async {
    final directory = await _directory();
    if (!await directory.exists()) return;
    await for (final item in directory.list()) {
      if (test(item.path)) await item.delete(recursive: true);
    }
  }
}
