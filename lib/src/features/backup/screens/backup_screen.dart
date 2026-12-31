import 'dart:io';

import 'package:core_theme/core_theme.dart';
import 'package:core_ui/core_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/security/system_handoff.dart';
import 'package:reflect/src/features/auth/providers/auth_providers.dart';
import 'package:reflect/src/features/backup/services/backup_service.dart';
import 'package:reflect/src/features/backup/widgets/import_preview_dialog.dart';
import 'package:reflect/src/features/entries/providers/entries_providers.dart';
import 'package:reflect/src/features/handoff/handoff_resumer.dart';

/// Encrypted backup: export the journal as a passphrase-protected
/// `.rfbackup` file, or restore one (merge or replace).
class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({this.pickedFile, super.key});

  /// A backup file the user picked before the app was locked or stopped.
  final String? pickedFile;

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  final _passphraseController = TextEditingController();
  final _confirmController = TextEditingController();
  String? _exportError;
  bool _exporting = false;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    if (widget.pickedFile case final path?) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _restore(path));
    }
  }

  @override
  void dispose() {
    _passphraseController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _export() async {
    final passphrase = _passphraseController.text;
    if (passphrase.length < BackupService.minPassphraseLength) {
      setState(() => _exportError =
          'Use at least ${BackupService.minPassphraseLength} characters');
      return;
    }
    if (passphrase != _confirmController.text) {
      setState(() => _exportError = 'Passphrases do not match');
      return;
    }
    setState(() {
      _exporting = true;
      _exportError = null;
    });
    try {
      final entries = await ref.read(entriesProvider.future);
      final dataKey = ref.read(sessionProvider.notifier).dataKey;
      final service = ref.read(backupServiceProvider);
      final work = ref.read(foregroundWorkProvider);
      final shared = await ref.read(fileSharerProvider).share(
            name: BackupService.suggestedFileName(
              ref.read(clockProvider).now(),
            ),
            type: BackupService.mimeType,
            subject: 'Reflect backup',
            prepare: (file) async {
              final unreadable = await work.run(
                () => service.export(
                  entries: entries,
                  passphrase: passphrase,
                  dataKey: dataKey,
                  to: file,
                ),
              );
              return _confirmBackup(
                sizeBytes: await file.length(),
                unreadable: unreadable,
              );
            },
          );
      if (shared && mounted) {
        _passphraseController.clear();
        _confirmController.clear();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _exportError = 'Could not create the backup');
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _import() async {
    final picker = ref.read(backupFilePickerProvider);
    final resumer = ref.read(handoffResumerProvider);
    final String? path;
    try {
      path = await SystemHandoff.run(picker.pick);
    } on PlatformException {
      _showSnack('Could not read that file');
      return;
    }
    if (ref.read(sessionProvider) != AuthStatus.unlocked) {
      resumer.keepBackup(path);
      return;
    }
    if (path != null) await _restore(path);
  }

  Future<void> _restore(String path) async {
    setState(() => _importing = true);
    final picked = File(path);
    try {
      final passphrase = await promptBackupPassphrase(context);
      if (passphrase == null || passphrase.isEmpty || !mounted) return;
      await ref.read(handoffCacheProvider).lend(
            (folder) => _restoreFrom(picked, passphrase, folder),
          );
    } on BackupException catch (e) {
      _showSnack(_describe(e.error));
    } catch (_) {
      _showSnack('Could not restore that file');
    } finally {
      if (await picked.exists()) await picked.delete();
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _restoreFrom(
    File picked,
    String passphrase,
    Directory folder,
  ) async {
    final session = ref.read(sessionProvider.notifier);
    final work = ref.read(foregroundWorkProvider);
    final backup = await work.run(
      () => ref.read(backupServiceProvider).open(
            backup: picked,
            passphrase: passphrase,
            unpackTo: folder,
            dataKey: session.dataKey,
            dataSalt: session.salt,
          ),
    );
    if (!mounted) return;

    final choice = await showImportPreviewDialog(context, backup: backup);
    if (choice == null || !mounted) return;

    await work.run(
      () => ref.read(entriesProvider.notifier).importBackup(
            backup,
            merge: choice == ImportMode.merge,
          ),
    );
    _showSnack(
      choice == ImportMode.merge
          ? 'Backup merged into your journal'
          : 'Journal replaced from backup',
    );
  }

  /// Whether to go on with a backup that is large or not complete.
  Future<bool> _confirmBackup({
    required int sizeBytes,
    required int unreadable,
  }) async {
    if (!mounted) return false;
    if (unreadable > 0 &&
        !await _confirm(
          title: 'Backup is not complete',
          message: '${unreadableItems(unreadable)} on this phone and cannot be '
              'backed up. Everything else is in the backup.',
        )) {
      return false;
    }
    if (sizeBytes <= BackupService.largeBackupBytes) return mounted;
    final mb = (sizeBytes / (1024 * 1024)).toStringAsFixed(0);
    return _confirm(
      title: 'Large backup',
      message: 'This backup is about $mb MB because of the photos and files it '
          'carries. Sharing or uploading it may be slow, and some apps limit '
          'attachment sizes.',
    );
  }

  Future<bool> _confirm({
    required String title,
    required String message,
  }) async {
    if (!mounted) return false;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Export anyway'),
          ),
        ],
      ),
    );
    return proceed == true && mounted;
  }

  static String _describe(BackupError error) => switch (error) {
        BackupError.wrongPassphrase => 'Wrong passphrase for this backup',
        BackupError.unsupportedVersion =>
          'This backup needs a newer version of Reflect',
        BackupError.invalidFormat => 'Not a Reflect backup file',
      };

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Backup')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          Text('Export', style: theme.textTheme.titleLarge),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Creates an encrypted backup of your entries, photos '
            'and files that you can keep anywhere. It can only be opened with the '
            'passphrase you choose here.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.md),
          VaultTextField(
            label: 'Backup passphrase',
            controller: _passphraseController,
            obscureText: true,
          ),
          const SizedBox(height: AppSpacing.md),
          VaultTextField(
            label: 'Confirm passphrase',
            controller: _confirmController,
            obscureText: true,
            errorText: _exportError,
          ),
          const SizedBox(height: AppSpacing.md),
          VaultButton(
            label: 'Export encrypted backup',
            isLoading: _exporting,
            onPressed: _export,
          ),
          const SizedBox(height: AppSpacing.xl),
          Text('Restore', style: theme.textTheme.titleLarge),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Open a .rfbackup file and either merge it into your current '
            'journal or replace everything with it.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.md),
          VaultButton(
            label: 'Import backup file',
            variant: VaultButtonVariant.secondary,
            isLoading: _importing,
            onPressed: _import,
          ),
        ],
      ),
    );
  }
}
