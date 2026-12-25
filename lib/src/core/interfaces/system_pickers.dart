import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

/// A system screen that hands back one file, as a path to the app's own copy.
abstract interface class IFileHandoff {
  /// What the system screen returned after Android had stopped the app behind
  /// it. Null when nothing is waiting; a file is returned once.
  Future<String?> takeInterrupted();
}

abstract interface class IPhotoPicker implements IFileHandoff {
  /// Null when the user cancels.
  Future<String?> pick(ImageSource source);
}

abstract interface class IBackupFilePicker implements IFileHandoff {
  /// Null when the user cancels.
  Future<String?> pick();
}

final class SystemPhotoPicker implements IPhotoPicker {
  final ImagePicker _picker = ImagePicker();

  @override
  Future<String?> pick(ImageSource source) async {
    final photo =
        await _picker.pickImage(source: source, requestFullMetadata: false);
    return photo?.path;
  }

  @override
  Future<String?> takeInterrupted() async {
    // Only Android stops an app that is waiting for a picker.
    if (!Platform.isAndroid) return null;
    return (await _picker.retrieveLostData()).file?.path;
  }
}

/// `MainActivity.kt`, whose result Android still delivers to a restarted app.
final class AndroidBackupFilePicker implements IBackupFilePicker {
  const AndroidBackupFilePicker();

  static const MethodChannel _channel = MethodChannel('reflect/backup_file');

  @override
  Future<String?> pick() => _channel.invokeMethod<String>('pick');

  @override
  Future<String?> takeInterrupted() =>
      _channel.invokeMethod<String>('takeInterrupted');
}

final class PluginBackupFilePicker implements IBackupFilePicker {
  const PluginBackupFilePicker();

  @override
  Future<String?> pick() async =>
      (await FilePicker.platform.pickFiles())?.files.single.path;

  @override
  Future<String?> takeInterrupted() async => null;
}
