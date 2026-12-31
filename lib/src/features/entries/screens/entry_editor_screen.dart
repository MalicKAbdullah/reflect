import 'dart:async';
import 'dart:io';

import 'package:core_theme/core_theme.dart';
import 'package:core_ui/core_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/interfaces/documents.dart';
import 'package:reflect/src/core/security/system_handoff.dart';
import 'package:reflect/src/features/attachments/models/entry_file.dart';
import 'package:reflect/src/features/attachments/services/entry_files.dart';
import 'package:reflect/src/features/attachments/widgets/editor_photo_strip.dart';
import 'package:reflect/src/features/attachments/widgets/entry_file_row.dart';
import 'package:reflect/src/features/auth/providers/auth_providers.dart';
import 'package:reflect/src/features/entries/models/entry_draft.dart';
import 'package:reflect/src/features/entries/providers/entries_providers.dart';
import 'package:reflect/src/features/entries/services/drafts.dart';
import 'package:reflect/src/features/entries/services/writing_prompts.dart';
import 'package:reflect/src/features/entries/widgets/entry_date_row.dart';
import 'package:reflect/src/features/entries/widgets/markdown_entry_body.dart';
import 'package:reflect/src/features/entries/widgets/mood_selector.dart';
import 'package:reflect/src/features/entries/widgets/tag_selector.dart';
import 'package:reflect/src/features/handoff/handoff_resumer.dart';

/// Create/edit screen with a daily writing prompt. What differs from the saved
/// entry is kept in [Drafts], on disk once typing pauses.
class EntryEditorScreen extends ConsumerStatefulWidget {
  const EntryEditorScreen({
    this.entryId,
    this.pickedFiles = const [],
    super.key,
  });

  final String? entryId;

  /// Files the user picked before the app was locked or stopped.
  final List<PickedDocument> pickedFiles;

  bool get isNew => entryId == null;

  @override
  ConsumerState<EntryEditorScreen> createState() => _EntryEditorScreenState();
}

class _EntryEditorScreenState extends ConsumerState<EntryEditorScreen> {
  static const Duration _debounce = Duration(milliseconds: 600);

  /// The entry as last saved; empty for a new one.
  late final EntryDraft _saved;

  /// Its date; null for a new one.
  late final DateTime? _savedDate;
  late final Drafts _drafts;
  late final EntryFiles _entryFiles;
  late final HandoffResumer _resumer;
  late final TextEditingController _titleController;
  late final TextEditingController _bodyController;
  Timer? _debounceTimer;
  int _mood = 3;
  List<String> _tags = const [];
  List<String> _photoIds = const [];

  /// Photos added in this editor session, not yet part of a saved entry.
  final List<String> _addedPhotoIds = [];
  List<EntryFile> _files = const [];

  /// See [EntryDraft.date].
  DateTime? _date;
  bool _photoBusy = false;
  bool _filesBusy = false;

  /// The name of the file being added.
  String? _adding;
  bool _draftSaved = false;

  /// The editor stays up while the journal is written; a second save would add
  /// the entry again and close the screen under this one.
  bool _saving = false;
  bool _preview = false;

  String get _draftKey => widget.entryId ?? Drafts.newEntryKey;

  /// Wraps the current selection with [left]/[right] (e.g. ** for bold),
  /// or inserts the pair at the cursor when nothing is selected.
  void _wrapSelection(String left, String right) {
    final value = _bodyController.value;
    final sel = value.selection;
    final start = sel.start < 0 ? value.text.length : sel.start;
    final end = sel.end < 0 ? value.text.length : sel.end;
    final selected = value.text.substring(start, end);
    final newText = value.text.replaceRange(start, end, '$left$selected$right');
    _bodyController.value = value.copyWith(
      text: newText,
      selection: TextSelection.collapsed(
        offset: end + left.length + right.length,
      ),
    );
  }

  /// Prepends [prefix] to the start of the line the cursor is on.
  void _prefixLine(String prefix) {
    final value = _bodyController.value;
    final pos = value.selection.start < 0 ? 0 : value.selection.start;
    final lineStart = pos == 0 ? 0 : value.text.lastIndexOf('\n', pos - 1) + 1;
    final newText = value.text.replaceRange(lineStart, lineStart, prefix);
    _bodyController.value = value.copyWith(
      text: newText,
      selection: TextSelection.collapsed(offset: pos + prefix.length),
    );
  }

  @override
  void initState() {
    super.initState();
    final entry = widget.entryId == null
        ? null
        : ref.read(entryByIdProvider(widget.entryId!));
    _saved = entry == null
        ? const EntryDraft()
        : EntryDraft(
            title: entry.title,
            body: entry.body,
            mood: entry.mood,
            tags: entry.tags,
            photoIds: entry.photoIds,
            files: entry.files,
          );
    _savedDate = entry?.createdAt;
    _entryFiles = ref.read(entryFilesProvider);
    _resumer = ref.read(handoffResumerProvider);
    _drafts = ref.read(draftsProvider)..opened(_draftKey);
    final shown = _drafts[_draftKey] ?? _saved;

    _titleController = TextEditingController(text: shown.title);
    _bodyController = TextEditingController(text: shown.body);
    _mood = shown.mood;
    _tags = shown.tags;
    _photoIds = List.of(shown.photoIds);
    _files = shown.files;
    _date = shown.date;
    _addedPhotoIds.addAll(
      shown.photoIds.where((id) => !_saved.photoIds.contains(id)),
    );

    _titleController.addListener(_onChanged);
    _bodyController.addListener(_onChanged);
    if (widget.pickedFiles.isNotEmpty) {
      _filesBusy = true;
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _attach(() async => widget.pickedFiles));
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    // Closed by the user, not by a lock: what is not added yet is not wanted.
    if (!_drafts.isLocked) _resumer.filesToAdd = const [];
    // Kept, its date or mood would turn up on the next new entry.
    if (widget.isNew && !_draft.hasContent) _drafts.update(_draftKey, null);
    unawaited(_drafts.closed(_draftKey));
    _titleController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  /// The draft follows every keystroke, so a lock at any moment has it.
  void _onChanged() {
    _drafts.update(_draftKey, _draft == _saved ? null : _draft);
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounce, _writeDraft);
  }

  EntryDraft get _draft => EntryDraft(
        title: _titleController.text,
        body: _bodyController.text,
        mood: _mood,
        tags: _tags,
        photoIds: List.of(_photoIds),
        files: _files,
        date: _date,
      );

  Future<void> _writeDraft() async {
    await _drafts.flush();
    if (mounted) setState(() => _draftSaved = _drafts[_draftKey] != null);
  }

  Future<void> _save() async {
    if (_saving) return;
    final body = _bodyController.text.trim();
    if (body.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Write something first')),
      );
      return;
    }
    _saving = true;
    try {
      final notifier = ref.read(entriesProvider.notifier);
      final title = _titleController.text.trim();
      final entry =
          widget.isNew ? null : ref.read(entryByIdProvider(widget.entryId!));
      // Restoring a backup can replace the entry a draft was started on; what
      // was written then becomes a new one.
      if (entry == null) {
        await notifier.addEntry(
          title: title,
          body: body,
          mood: _mood,
          tags: _tags,
          photoIds: List.of(_photoIds),
          files: _files,
          createdAt: _date,
        );
      } else {
        await notifier.updateEntry(
          entry.copyWith(
            title: title,
            body: body,
            mood: _mood,
            tags: _tags,
            photoIds: List.of(_photoIds),
            files: _files,
            createdAt: _date,
          ),
        );
        // Photos and files removed from a saved entry are deleted only now, so
        // backing out of the edit never loses them.
        final dropped =
            entry.photoIds.where((id) => !_photoIds.contains(id)).toList();
        if (dropped.isNotEmpty) {
          await ref.read(attachmentServiceProvider).deletePhotos(dropped);
        }
        await _entryFiles.delete([
          for (final file in entry.files)
            if (!_files.contains(file)) file.id,
        ]);
      }
      _addedPhotoIds.clear();
      _debounceTimer?.cancel();
      await _drafts.discard(_draftKey);
    } finally {
      _saving = false;
    }
    if (mounted) context.pop();
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete entry?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(entriesProvider.notifier).deleteEntry(widget.entryId!);
    if (mounted) context.pop();
  }

  Future<void> _addPhoto(ImageSource source) async {
    setState(() => _photoBusy = true);
    try {
      final session = ref.read(sessionProvider.notifier);
      // Android may stop the app behind the picker. An untouched entry is
      // kept too, for the photo to come back to.
      _drafts.update(_draftKey, _draft);
      await _drafts.flush();
      final picker = ref.read(photoPickerProvider);
      final resumer = ref.read(handoffResumerProvider);
      final photo = await SystemHandoff.run(() => picker.pick(source));
      if (ref.read(sessionProvider) != AuthStatus.unlocked) {
        resumer.keepPhoto(photo);
        return;
      }
      if (photo == null) return;
      final id = await ref.read(attachmentServiceProvider).importPicked(
            File(photo),
            key: session.dataKey,
            salt: session.salt,
          );
      if (id == null) {
        _snack('That photo could not be read');
        return;
      }
      if (!mounted) {
        // Screen went away mid-import — do not leave an orphaned file.
        await ref.read(attachmentServiceProvider).deletePhoto(id);
        return;
      }
      setState(() {
        _photoIds = [..._photoIds, id];
        _addedPhotoIds.add(id);
      });
    } catch (_) {
      _snack('Could not add the photo');
    } finally {
      if (mounted) {
        setState(() => _photoBusy = false);
        _onChanged();
      }
    }
  }

  Future<void> _removePhoto(String id) async {
    setState(() => _photoIds = _photoIds.where((p) => p != id).toList());
    _onChanged();
    if (_addedPhotoIds.remove(id)) {
      // Never referenced by a saved entry — safe to delete right away.
      await ref.read(attachmentServiceProvider).deletePhoto(id);
    }
  }

  Future<void> _pickFiles() => _attach(_entryFiles.pick);

  /// Adds the files [pick] returns, one at a time.
  Future<void> _attach(Future<List<PickedDocument>> Function() pick) async {
    setState(() => _filesBusy = true);
    try {
      // Android may stop the app behind the picker, and a lock closes the
      // editor. An untouched entry is kept too, for the files to come back to.
      _drafts.update(_draftKey, _draft);
      await _drafts.flush();
      _resumer.filesToAdd = await pick();
      while (mounted && _resumer.filesToAdd.isNotEmpty) {
        if (ref.read(sessionProvider) != AuthStatus.unlocked) return;
        final picked = _resumer.filesToAdd.first;
        setState(() => _adding = picked.name);
        final EntryFile added;
        try {
          added = await _entryFiles.add(picked);
        } catch (_) {
          if (!mounted) return;
          _resumer.filesToAdd = _resumer.filesToAdd.sublist(1);
          _snack('Could not add ${picked.name}');
          continue;
        }
        if (!mounted || ref.read(sessionProvider) != AuthStatus.unlocked) {
          await _entryFiles.delete([added.id]);
          return;
        }
        _resumer.filesToAdd = _resumer.filesToAdd.sublist(1);
        setState(() => _files = [..._files, added]);
        _onChanged();
      }
    } catch (_) {
      _snack('Could not open the file picker');
    } finally {
      if (mounted) {
        setState(() {
          _filesBusy = false;
          _adding = null;
        });
        _onChanged();
      }
    }
  }

  Future<void> _removeFile(EntryFile file) async {
    setState(() => _files = [
          for (final other in _files)
            if (other != file) other,
        ]);
    _onChanged();
    if (_saved.files.contains(file)) return;
    // Only the draft on disk still refers to it.
    await _drafts.flush();
    await _entryFiles.delete([file.id]);
  }

  DateTime get _shownDate =>
      _date ?? _savedDate ?? ref.read(clockProvider).now();

  /// Any day up to today: a day that is still to come would break the counts
  /// that end today, and be the newest entry until it is over.
  Future<void> _pickDay() async {
    final shown = _shownDate;
    final today = DateUtils.dateOnly(ref.read(clockProvider).now());
    final day = DateUtils.dateOnly(shown);
    final picked = await showDatePicker(
      context: context,
      initialDate: day,
      firstDate: DateTime(1),
      // An entry can already be later, written while the clock was wrong.
      lastDate: day.isAfter(today) ? day : today,
    );
    if (picked == null) return;
    _setDate(
      shown.copyWith(year: picked.year, month: picked.month, day: picked.day),
    );
  }

  Future<void> _pickTime() async {
    final shown = _shownDate;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(shown),
    );
    if (picked == null) return;
    _setDate(DateUtils.dateOnly(shown)
        .copyWith(hour: picked.hour, minute: picked.minute));
  }

  void _setDate(DateTime date) {
    if (!mounted) return;
    setState(() => _date = date == _savedDate ? null : date);
    _onChanged();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final c = SuiteColors.of(context);
    final prompt = WritingPrompts.forDate(ref.watch(clockProvider).now());
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? 'New entry' : 'Edit entry'),
        actions: [
          if (_draftSaved)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.xs),
              child: Center(
                child: Text(
                  'Draft saved',
                  style: AppTextStyles.caption.copyWith(color: c.textTertiary),
                ),
              ),
            ),
          IconButton(
            icon: Icon(
                _preview ? Icons.edit_outlined : Icons.visibility_outlined),
            tooltip: _preview ? 'Edit' : 'Preview',
            onPressed: () => setState(() => _preview = !_preview),
          ),
          if (!widget.isNew)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Delete',
              onPressed: _delete,
            ),
          IconButton(
            icon: const Icon(Icons.check),
            tooltip: 'Save',
            // Saving now would leave out what is still being added.
            onPressed: _photoBusy || _filesBusy ? null : _save,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.gutter),
        children: [
          if (widget.isNew)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: VaultCard(
                color: c.accentContainer,
                radius: AppSpacing.radiusMd,
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  children: [
                    Icon(Icons.tips_and_updates_outlined,
                        size: 20, color: c.accent),
                    const SizedBox(width: AppSpacing.smd),
                    Expanded(
                      child: Text(
                        prompt,
                        style: AppTextStyles.bodyMedium
                            .copyWith(color: c.textPrimary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          EntryDateRow(
            date: _date ?? _savedDate,
            now: ref.watch(clockProvider).now(),
            onPickDay: _pickDay,
            onPickTime: _pickTime,
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _titleController,
            textCapitalization: TextCapitalization.sentences,
            style: AppTextStyles.h4.copyWith(color: c.textPrimary),
            decoration: const InputDecoration(hintText: 'Title (optional)'),
          ),
          const SizedBox(height: AppSpacing.md),
          if (!_preview) ...[
            _MarkdownToolbar(
              onBold: () => _wrapSelection('**', '**'),
              onItalic: () => _wrapSelection('*', '*'),
              onHeading: () => _prefixLine('## '),
              onBullet: () => _prefixLine('- '),
              onQuote: () => _prefixLine('> '),
            ),
            const SizedBox(height: AppSpacing.xs),
            TextField(
              controller: _bodyController,
              textCapitalization: TextCapitalization.sentences,
              maxLines: null,
              minLines: 8,
              keyboardType: TextInputType.multiline,
              style: AppTextStyles.body.copyWith(color: c.textPrimary),
              decoration: const InputDecoration(
                hintText: 'What is on your mind?',
                helperText: 'Markdown supported. Tap the eye to preview.',
              ),
            ),
          ] else
            VaultCard(
              child: SizedBox(
                width: double.infinity,
                child: _bodyController.text.trim().isEmpty
                    ? Text(
                        'Nothing to preview yet.',
                        style: AppTextStyles.bodySmall
                            .copyWith(color: c.textTertiary),
                      )
                    : MarkdownEntryBody(
                        data: _bodyController.text,
                        baseStyle: AppTextStyles.body
                            .copyWith(color: c.textPrimary, height: 1.6),
                      ),
              ),
            ),
          const SizedBox(height: AppSpacing.md),
          const SectionHeader(title: 'How do you feel?'),
          MoodSelector(
            selected: _mood,
            onChanged: (mood) {
              setState(() => _mood = mood);
              _onChanged();
            },
          ),
          const SizedBox(height: AppSpacing.md),
          const SectionHeader(title: 'Photos'),
          EditorPhotoStrip(
            photoIds: _photoIds,
            busy: _photoBusy,
            onAdd: _addPhoto,
            onRemove: _removePhoto,
          ),
          const SizedBox(height: AppSpacing.md),
          const SectionHeader(title: 'Files'),
          for (final file in _files)
            EntryFileRow(
              key: ValueKey(file.id),
              file: file,
              onRemove: () => _removeFile(file),
            ),
          if (_adding case final name?) AddingFileRow(name: name),
          AddFilesRow(onTap: _filesBusy ? null : _pickFiles),
          const SizedBox(height: AppSpacing.md),
          const SectionHeader(title: 'Tags'),
          TagSelector(
            selected: _tags,
            onChanged: (tags) {
              setState(() => _tags = tags);
              _onChanged();
            },
          ),
          const SizedBox(height: AppSpacing.xxl),
        ],
      ),
    );
  }
}

/// A compact Markdown formatting toolbar for the entry editor.
class _MarkdownToolbar extends StatelessWidget {
  const _MarkdownToolbar({
    required this.onBold,
    required this.onItalic,
    required this.onHeading,
    required this.onBullet,
    required this.onQuote,
  });

  final VoidCallback onBold;
  final VoidCallback onItalic;
  final VoidCallback onHeading;
  final VoidCallback onBullet;
  final VoidCallback onQuote;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          tooltip: 'Bold',
          icon: const Icon(Icons.format_bold),
          onPressed: onBold,
        ),
        IconButton(
          tooltip: 'Italic',
          icon: const Icon(Icons.format_italic),
          onPressed: onItalic,
        ),
        IconButton(
          tooltip: 'Heading',
          icon: const Icon(Icons.title),
          onPressed: onHeading,
        ),
        IconButton(
          tooltip: 'Bulleted list',
          icon: const Icon(Icons.format_list_bulleted),
          onPressed: onBullet,
        ),
        IconButton(
          tooltip: 'Quote',
          icon: const Icon(Icons.format_quote),
          onPressed: onQuote,
        ),
      ],
    );
  }
}
