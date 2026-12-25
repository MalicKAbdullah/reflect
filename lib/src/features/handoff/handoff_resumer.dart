import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/router/app_router.dart';
import 'package:reflect/src/features/auth/providers/auth_providers.dart';
import 'package:reflect/src/features/entries/providers/entries_providers.dart';
import 'package:reflect/src/features/entries/services/drafts.dart';

/// After an unlock, picks up what the user was doing when the session ended:
/// an entry being written, with the photo a picker brought back for it, or a
/// backup picked for restoring.
final handoffResumerProvider = Provider<HandoffResumer>(HandoffResumer.new);

final class HandoffResumer {
  HandoffResumer(this._ref);

  final Ref _ref;

  /// Files that came back to a session which had just locked.
  String? _photo;
  String? _backup;

  void keepPhoto(String? path) => _photo = path;

  void keepBackup(String? path) => _backup = path;

  Future<void> resume() async {
    final entry = _ref.read(draftsProvider).takeInterrupted();
    if (entry != null) await _resumeWriting(entry);
    final backup =
        _backup ?? await _ref.read(backupFilePickerProvider).takeInterrupted();
    _backup = null;
    await _ref.read(handoffCacheProvider).clear(keep: backup);
    if (entry == null && backup != null) {
      _open(AppRoutes.backup, extra: backup);
    }
  }

  Future<void> _resumeWriting(String key) async {
    final session = _ref.read(sessionProvider.notifier);
    final drafts = _ref.read(draftsProvider);
    final photo =
        _photo ?? await _ref.read(photoPickerProvider).takeInterrupted();
    _photo = null;
    if (photo != null) {
      final id = await _ref.read(attachmentServiceProvider).importPicked(
            File(photo),
            key: session.dataKey,
            salt: session.salt,
          );
      final draft = drafts[key];
      if (id != null && draft != null) drafts.update(key, draft.withPhoto(id));
    }
    // The editor reads the entry it edits when it opens.
    await _ref.read(entriesProvider.future);
    _open(
      key == Drafts.newEntryKey ? AppRoutes.newEntry : AppRoutes.editEntry(key),
    );
  }

  void _open(String route, {Object? extra}) {
    if (_ref.read(sessionProvider) != AuthStatus.unlocked) return;
    _ref.read(appRouterProvider).push<void>(route, extra: extra).ignore();
  }
}
