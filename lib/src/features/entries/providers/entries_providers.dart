import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/features/attachments/models/entry_file.dart';
import 'package:reflect/src/features/auth/providers/auth_providers.dart';
import 'package:reflect/src/features/backup/services/backup_service.dart';
import 'package:reflect/src/features/entries/models/journal_entry.dart';
import 'package:reflect/src/features/search/providers/search_providers.dart';
import 'package:uuid/uuid.dart';

final entriesProvider =
    AsyncNotifierProvider<EntriesNotifier, List<JournalEntry>>(
  EntriesNotifier.new,
);

/// Decrypted entries for the current unlocked session, newest first.
/// Rebuilds (and drops plaintext) whenever the session locks.
/// Open (non-final) so widget tests can substitute a fake notifier.
class EntriesNotifier extends AsyncNotifier<List<JournalEntry>> {
  static const _uuid = Uuid();

  /// Ends with the last change, failed or not. Each change writes the whole
  /// journal, so one that did not wait for the one before would undo it.
  Future<void> _lastChange = Future.value();

  Future<T> _inTurn<T>(Future<T> Function() change) {
    final changed = _lastChange.then((_) => change());
    _lastChange = changed.then((_) {}, onError: (_) {});
    return changed;
  }

  @override
  Future<List<JournalEntry>> build() async {
    final status = ref.watch(sessionProvider);
    if (status != AuthStatus.unlocked) {
      ref.read(searchIndexProvider).clear();
      return const [];
    }
    final session = ref.read(sessionProvider.notifier);
    final files = ref.read(entryFilesProvider);
    // Both before the journal is read: nothing can be attached until it is, and
    // a lock empties the drafts.
    final unsaved = ref.read(draftsProvider).fileIds;
    final stored = await files.stored();
    final entries = List.of(
      await ref.read(journalRepositoryProvider).load(session.dataKey),
    );
    _sort(entries);
    ref.read(searchIndexProvider).buildFrom(entries);
    // What the app was stopped with while it was adding a file.
    unawaited(
      files.delete(stored.difference({..._fileIds(entries), ...unsaved})),
    );
    return entries;
  }

  /// A new entry gets the current time unless the user chose [createdAt].
  Future<JournalEntry> addEntry({
    required String body,
    required int mood,
    String title = '',
    List<String> tags = const [],
    List<String> photoIds = const [],
    List<EntryFile> files = const [],
    DateTime? createdAt,
  }) =>
      _inTurn(() async {
        final now = ref.read(clockProvider).now();
        final entry = JournalEntry(
          id: _uuid.v4(),
          title: title,
          body: body,
          mood: mood,
          tags: tags,
          photoIds: photoIds,
          files: files,
          createdAt: createdAt ?? now,
          updatedAt: now,
        );
        final entries = [entry, ...await future];
        _sort(entries);
        await _persist(entries);
        ref.read(searchIndexProvider).addEntry(entry);
        state = AsyncData(entries);
        return entry;
      });

  Future<void> updateEntry(JournalEntry updated) => _inTurn(() async {
        final stamped =
            updated.copyWith(updatedAt: ref.read(clockProvider).now());
        final entries = (await future)
            .map((e) => e.id == stamped.id ? stamped : e)
            .toList();
        _sort(entries);
        await _persist(entries);
        ref.read(searchIndexProvider).updateEntry(stamped);
        state = AsyncData(entries);
      });

  /// Deletes the entry, its unsaved changes and the encrypted photos and
  /// files of both.
  Future<void> deleteEntry(String id) => _inTurn(() async {
        final current = await future;
        JournalEntry? victim;
        for (final e in current) {
          if (e.id == id) {
            victim = e;
            break;
          }
        }
        final drafts = ref.read(draftsProvider);
        final photoIds = {...?victim?.photoIds, ...?drafts[id]?.photoIds};
        final fileIds = {
          for (final file in [...?victim?.files, ...?drafts[id]?.files])
            file.id,
        };
        final entries = current.where((e) => e.id != id).toList();
        await _persist(entries);
        ref.read(searchIndexProvider).removeEntry(id);
        state = AsyncData(entries);
        await drafts.discard(id);
        if (photoIds.isNotEmpty) {
          await ref
              .read(attachmentServiceProvider)
              .deletePhotos(photoIds.toList());
        }
        await ref.read(entryFilesProvider).delete(fileIds);
      });

  /// Applies an opened backup: merge by id (newer updatedAt wins) or replace
  /// the whole journal. Its photos and files come first, so that no entry
  /// refers to one that is not there yet.
  Future<void> importBackup(OpenedBackup backup, {required bool merge}) =>
      _inTurn(() async {
        final photos = ref.read(attachmentServiceProvider);
        final files = ref.read(entryFilesProvider);
        // Read now: a lock empties the drafts.
        final drafts = ref.read(draftsProvider);
        final unsavedPhotos = drafts.photoIds;
        final unsavedFiles = drafts.fileIds;
        final current = await future;
        final entries =
            BackupService.merge(merge ? current : const [], backup.entries);
        final photoIds = {for (final entry in entries) ...entry.photoIds};
        final fileIds = _fileIds(entries);
        for (final MapEntry(key: id, value: photo) in backup.photos.entries) {
          if (photoIds.contains(id)) {
            await photos.restore(id, photo);
          }
        }
        for (final MapEntry(key: id, value: file) in backup.files.entries) {
          if (fileIds.contains(id)) {
            await files.restore(id, file);
          }
        }
        await _persist(entries);
        ref.read(searchIndexProvider).buildFrom(entries);
        state = AsyncData(entries);
        await photos.sweepOrphans({...photoIds, ...unsavedPhotos});
        final stored = await files.stored();
        await files.delete(stored.difference({...fileIds, ...unsavedFiles}));
      });

  /// Renames [from] to [to] on every entry carrying the tag (deduplicated).
  Future<int> renameTag(String from, String to) =>
      _rewriteTags((tags) => tags.contains(from)
          ? [
              for (final t in tags)
                if (t != from) t,
              if (!tags.contains(to)) to,
            ]
          : null);

  /// Removes [tag] from every entry carrying it.
  Future<int> deleteTag(String tag) => _rewriteTags((tags) => tags.contains(tag)
      ? [
          for (final t in tags)
            if (t != tag) t,
        ]
      : null);

  /// Rewrites tags on affected entries in one persisted pass. [transform]
  /// returns the new tag list, or null when the entry is untouched.
  Future<int> _rewriteTags(
    List<String>? Function(List<String> tags) transform,
  ) =>
      _inTurn(() async {
        final now = ref.read(clockProvider).now();
        final drafts = ref.read(draftsProvider).rewriteTags(transform);
        var changed = 0;
        final entries = (await future).map((entry) {
          final next = transform(entry.tags);
          if (next == null) return entry;
          changed++;
          return entry.copyWith(tags: next, updatedAt: now);
        }).toList();
        if (changed > 0) {
          await _persist(entries);
          ref.read(searchIndexProvider).buildFrom(entries);
          state = AsyncData(entries);
        }
        await drafts;
        return changed;
      });

  Future<void> _persist(List<JournalEntry> entries) {
    final session = ref.read(sessionProvider.notifier);
    return ref
        .read(journalRepositoryProvider)
        .save(entries, session.dataKey, session.salt);
  }

  static Set<String> _fileIds(List<JournalEntry> entries) => {
        for (final entry in entries)
          for (final file in entry.files) file.id,
      };

  static void _sort(List<JournalEntry> entries) =>
      entries.sort((a, b) => b.createdAt.compareTo(a.createdAt));
}

/// Lookup of a single entry by id (null if deleted).
final entryByIdProvider = Provider.family<JournalEntry?, String>((ref, id) {
  final entries = ref.watch(entriesProvider).valueOrNull ?? const [];
  for (final entry in entries) {
    if (entry.id == id) return entry;
  }
  return null;
});
