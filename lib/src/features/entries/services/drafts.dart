import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:core_crypto/core_crypto.dart';
import 'package:reflect/src/core/interfaces/journal_file_store.dart';
import 'package:reflect/src/features/entries/models/entry_draft.dart';

/// Unsaved writing, by entry id ([newEntryKey] for a new entry). Readable only
/// while the session is unlocked; on disk it is encrypted with the session key,
/// so a lock or Android stopping the app loses none of it.
final class Drafts {
  Drafts({
    required IJournalFileStore fileStore,
    required CipherService cipher,
  })  : _fileStore = fileStore,
        _cipher = cipher;

  static const String newEntryKey = 'new';

  final IJournalFileStore _fileStore;
  final CipherService _cipher;

  Map<String, EntryDraft> _drafts = {};

  /// The entry whose editor is on screen.
  String? _open;

  /// Null while locked.
  Uint8List? _key;
  Uint8List? _salt;

  bool get isLocked => _key == null;

  /// Whether memory is ahead of the file.
  bool _dirty = false;

  /// Ends with the last write, failed or not, so that writes and reads of the
  /// file never overlap.
  Future<void> _idle = Future.value();

  EntryDraft? operator [](String key) => _drafts[key];

  /// Photos no saved entry refers to yet.
  Set<String> get photoIds => {for (final d in _drafts.values) ...d.photoIds};

  /// Attached files no saved entry refers to yet.
  Set<String> get fileIds => {
        for (final d in _drafts.values)
          for (final file in d.files) file.id,
      };

  /// Reads the drafts for a session that is opening with [key].
  Future<void> unlock({required Uint8List key, required Uint8List salt}) async {
    await _idle;
    final json = await _read(key);
    _wipeKey();
    _key = Uint8List.fromList(key);
    _salt = salt;
    _open = json?['open'] as String?;
    _drafts = {
      if (json != null)
        for (final MapEntry(:key, :value)
            in (json['drafts'] as Map<String, dynamic>).entries)
          key: EntryDraft.fromJson(value as Map<String, dynamic>),
    };
    _dirty = false;
  }

  /// Writes what is not on disk yet, then forgets the text and the key.
  Future<void> lock() {
    final written = flush();
    _wipeKey();
    _drafts = {};
    _open = null;
    return written;
  }

  /// Keeps [draft] in memory until the next [flush]; null drops it. Ignored
  /// once locked, when no text may be in memory.
  void update(String key, EntryDraft? draft) {
    if (_key == null || _drafts[key] == draft) return;
    if (draft == null) {
      _drafts.remove(key);
    } else {
      _drafts[key] = draft;
    }
    _dirty = true;
  }

  Future<void> discard(String key) {
    update(key, null);
    return flush();
  }

  /// Carries a tag rename or removal into unsaved writing, which would
  /// otherwise undo it when saved. [transform] returns a draft's new tags, or
  /// null to leave them.
  Future<void> rewriteTags(
    List<String>? Function(List<String> tags) transform,
  ) {
    for (final MapEntry(:key, :value) in _drafts.entries.toList()) {
      final tags = transform(value.tags);
      if (tags != null) update(key, value.withTags(tags));
    }
    return flush();
  }

  void opened(String key) {
    _open = key;
    _dirty = true;
  }

  /// A lock also takes the editor off the screen, but does not count as
  /// closing it.
  Future<void> closed(String key) async {
    if (_key == null || _open != key) return;
    _open = null;
    _dirty = true;
    await flush();
  }

  /// The unsaved entry whose editor was on screen when the last session ended.
  /// Returned once.
  String? takeInterrupted() {
    final key = _open;
    _open = null;
    return _drafts.containsKey(key) ? key : null;
  }

  Future<void> flush() {
    final sessionKey = _key;
    if (sessionKey == null || !_dirty) return _idle;
    _dirty = false;
    final json = _drafts.isEmpty
        ? null
        : {
            'open': _open,
            'drafts': {
              for (final MapEntry(:key, :value) in _drafts.entries)
                key: value.toJson(),
            },
          };
    // The session's own key is zeroed as soon as it locks.
    final key = Uint8List.fromList(sessionKey);
    final salt = _salt!;
    final written = _idle
        .then((_) => _write(json, key, salt))
        .whenComplete(() => key.fillRange(0, key.length, 0));
    _idle = written.then((_) {}, onError: (_) => _dirty = true);
    return written;
  }

  /// Follows the data key when it changes.
  Future<void> rekey({
    required Uint8List oldKey,
    required Uint8List newKey,
    required Uint8List newSalt,
  }) async {
    await flush();
    final json = await _read(oldKey);
    if (json != null) await _write(json, newKey, newSalt);
  }

  Future<void> erase() async {
    _dirty = false;
    await lock();
    await _fileStore.delete();
  }

  Future<Map<String, dynamic>?> _read(Uint8List key) async {
    final bytes = await _fileStore.read();
    if (bytes == null) return null;
    final String json;
    try {
      json = await _cipher.decrypt(
        payload: EncryptedPayload.fromBytes(bytes),
        keyBytes: key,
      );
    } catch (_) {
      // AES-GCM refused the key: the app was stopped halfway through a
      // password change, after the journal moved to the new key and before
      // this file did. The journal still has to open.
      return null;
    }
    return jsonDecode(json) as Map<String, dynamic>;
  }

  Future<void> _write(
    Map<String, dynamic>? json,
    Uint8List key,
    Uint8List salt,
  ) async {
    if (json == null) return _fileStore.delete();
    final payload = await _cipher.encrypt(
      plaintext: jsonEncode(json),
      keyBytes: key,
      salt: salt,
    );
    await _fileStore.write(payload.toBytes());
  }

  void _wipeKey() {
    _key?.fillRange(0, _key!.length, 0);
    _key = null;
    _salt = null;
  }
}
