import 'dart:typed_data';

import 'package:reflect/src/core/security/handoff_cache.dart';
import 'package:reflect/src/core/security/system_handoff.dart';

/// Opens the system share sheet for the file at [path].
typedef ShareSheet = Future<void> Function(String path, String subject);

/// Shares a file and leaves no copy of it behind.
final class FileSharer {
  const FileSharer({required HandoffCache cache, required ShareSheet sheet})
      : _cache = cache,
        _sheet = sheet;

  final HandoffCache _cache;
  final ShareSheet _sheet;

  /// Completes once the user is back in Reflect. By then the other app has
  /// taken the file: Android ends its access when its screen closes.
  Future<void> share({
    required String name,
    required Uint8List bytes,
    required String subject,
  }) async {
    try {
      final file = await _cache.write(name, bytes);
      await SystemHandoff.run(() => _sheet(file.path, subject));
    } finally {
      await _cache.clear();
    }
  }
}
