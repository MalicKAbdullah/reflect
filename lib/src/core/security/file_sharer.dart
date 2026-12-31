import 'dart:io';

import 'package:reflect/src/core/interfaces/documents.dart';
import 'package:reflect/src/core/security/handoff_cache.dart';
import 'package:reflect/src/core/security/system_handoff.dart';

/// Shares a file and leaves no copy of it behind.
final class FileSharer {
  const FileSharer({
    required HandoffCache cache,
    required IDocuments documents,
  })  : _cache = cache,
        _documents = documents;

  final HandoffCache _cache;
  final IDocuments _documents;

  /// Shares what [prepare] writes, unless it returns false, and returns the
  /// same. Completes once the user is back in Reflect. By then the other app has taken the file: Android
  /// ends its access when its screen closes.
  Future<bool> share({
    required String name,
    required String type,
    required String subject,
    required Future<bool> Function(File file) prepare,
  }) async {
    try {
      return await _cache.lend((folder) async {
        // The name goes to the other app separately: not every name the user's
        // file may have is one this file system can store.
        final file = File('${folder.path}${Platform.pathSeparator}shared');
        if (!await prepare(file)) return false;
        await SystemHandoff.run(
          () => _documents.share(
            file,
            name: name,
            type: type,
            subject: subject,
          ),
        );
        return true;
      });
    } finally {
      // Share plugins make copies of their own.
      await _cache.clear();
    }
  }
}
