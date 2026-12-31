import 'package:core_theme/core_theme.dart';
import 'package:core_ui/core_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/interfaces/documents.dart';
import 'package:reflect/src/core/security/sealed_stream.dart';
import 'package:reflect/src/features/attachments/models/entry_file.dart';

/// One attached file: tapping it opens it in another app. It can be removed
/// in the editor, and saved or shared where the entry is read.
class EntryFileRow extends ConsumerStatefulWidget {
  const EntryFileRow({required this.file, this.onRemove, super.key});

  final EntryFile file;

  /// Set in the editor.
  final VoidCallback? onRemove;

  @override
  ConsumerState<EntryFileRow> createState() => _EntryFileRowState();
}

class _EntryFileRowState extends ConsumerState<EntryFileRow> {
  bool _busy = false;

  /// Decrypts the file for [use]. Returns once the user is back in Reflect.
  Future<void> _run(Future<void> Function() use, String failure) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    String? message;
    try {
      await use();
    } on DamagedFileException {
      message = 'This file is missing or damaged';
    } on NoAppException {
      message = 'No app on this phone opens this file';
    } catch (_) {
      message = failure;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _open() => _run(
        () => ref.read(entryFilesProvider).open(widget.file),
        'Could not open the file',
      );

  void _share() => _run(
        () => ref.read(entryFilesProvider).share(widget.file),
        'Could not share the file',
      );

  void _save() => _run(
        () async {
          final messenger = ScaffoldMessenger.of(context);
          if (await ref.read(entryFilesProvider).save(widget.file)) {
            messenger.showSnackBar(const SnackBar(content: Text('File saved')));
          }
        },
        'Could not save the file',
      );

  @override
  Widget build(BuildContext context) {
    final onRemove = widget.onRemove;
    return _FileCard(
      icon: _icon(widget.file.type),
      name: widget.file.name,
      detail: fileSize(widget.file.size),
      onTap: _busy ? null : _open,
      trailing: _busy
          ? const _Spinner()
          : onRemove != null
              ? IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Remove file',
                  onPressed: onRemove,
                )
              : PopupMenuButton<VoidCallback>(
                  tooltip: 'More',
                  onSelected: (action) => action(),
                  itemBuilder: (_) => [
                    if (ref.read(entryFilesProvider).canSave)
                      PopupMenuItem(
                        value: _save,
                        child: const Text('Save a copy'),
                      ),
                    PopupMenuItem(value: _share, child: const Text('Share')),
                  ],
                ),
    );
  }

  static IconData _icon(String type) => switch (type.split('/')) {
        ['image', ...] => Icons.image_outlined,
        ['video', ...] => Icons.movie_outlined,
        ['audio', ...] => Icons.audio_file_outlined,
        ['text', ...] => Icons.description_outlined,
        ['application', 'pdf'] => Icons.picture_as_pdf_outlined,
        _ => Icons.insert_drive_file_outlined,
      };
}

/// The file being encrypted into the entry.
class AddingFileRow extends StatelessWidget {
  const AddingFileRow({required this.name, super.key});

  final String name;

  @override
  Widget build(BuildContext context) => _FileCard(
        icon: Icons.insert_drive_file_outlined,
        name: name,
        detail: 'Adding',
        trailing: const _Spinner(),
      );
}

/// Opens the file picker; disabled while files are being added.
class AddFilesRow extends StatelessWidget {
  const AddFilesRow({required this.onTap, super.key});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          icon: const Icon(Icons.attach_file),
          label: const Text('Add files'),
          onPressed: onTap,
        ),
      );
}

class _FileCard extends StatelessWidget {
  const _FileCard({
    required this.icon,
    required this.name,
    required this.detail,
    required this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String name;
  final String detail;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = SuiteColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: VaultCard(
        onTap: onTap,
        radius: AppSpacing.radiusMd,
        padding: const EdgeInsetsDirectional.only(
          start: AppSpacing.md,
          end: AppSpacing.xs,
          top: AppSpacing.xs,
          bottom: AppSpacing.xs,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Icon(icon, color: c.accent),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.bodyMedium
                          .copyWith(color: c.textPrimary),
                    ),
                    Text(
                      detail,
                      style:
                          AppTextStyles.caption.copyWith(color: c.textTertiary),
                    ),
                  ],
                ),
              ),
              trailing,
            ],
          ),
        ),
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) => const SizedBox.square(
        dimension: 48,
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
}

/// "2.4 MB".
String fileSize(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${NumberFormat(unit < 2 ? '0' : '0.0').format(value)} ${units[unit]}';
}
