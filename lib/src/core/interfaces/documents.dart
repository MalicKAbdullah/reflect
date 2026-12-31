import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

/// A file the user chose in a system screen, still where they keep it.
final class PickedDocument {
  const PickedDocument(
      {required this.uri, required this.name, required this.type});

  final Uri uri;
  final String name;

  /// MIME type.
  final String type;
}

/// No app on the phone opens this type of file.
final class NoAppException implements Exception {
  const NoAppException();
}

/// System screens for files of any type. [open] and [share] complete once the
/// user is back in Reflect.
abstract interface class IDocuments {
  /// Empty when the user cancels.
  Future<List<PickedDocument>> pick();

  /// What the user picked in a picker Android stopped the app behind. Returned
  /// once.
  Future<List<PickedDocument>> takeInterrupted();

  /// Throws [NoAppException].
  Future<void> open(File file, {required String name, required String type});

  Future<void> share(
    File file, {
    required String name,
    required String type,
    required String subject,
  });

  /// Whether [create] works here. Elsewhere the share sheet saves files.
  bool get canCreate;

  /// Lets the user choose a place for a new file. Null when they cancel.
  Future<Uri?> create({required String name, required String type});

  /// Deletes a file from [create] that could not be written.
  Future<void> discard(Uri created);
}

/// `DocumentScreens.kt`, whose picker result Android still delivers to a
/// restarted app.
final class AndroidDocuments implements IDocuments {
  const AndroidDocuments();

  static const MethodChannel _channel = MethodChannel('reflect/documents');

  @override
  Future<List<PickedDocument>> pick() => _files('pick');

  @override
  Future<List<PickedDocument>> takeInterrupted() => _files('takeInterrupted');

  Future<List<PickedDocument>> _files(String method) async => [
        for (final file in (await _channel.invokeListMethod<Map>(method))!)
          PickedDocument(
            uri: Uri.parse(file['uri'] as String),
            name: file['name'] as String,
            type: file['type'] as String,
          ),
      ];

  @override
  Future<void> open(
    File file, {
    required String name,
    required String type,
  }) async {
    try {
      await _channel.invokeMethod<void>(
        'open',
        {'path': file.path, 'name': name, 'type': type},
      );
    } on PlatformException catch (e) {
      if (e.code == 'no_app') throw const NoAppException();
      rethrow;
    }
  }

  @override
  Future<void> share(
    File file, {
    required String name,
    required String type,
    required String subject,
  }) =>
      _channel.invokeMethod<void>('share', {
        'path': file.path,
        'name': name,
        'type': type,
        'subject': subject,
      });

  @override
  bool get canCreate => true;

  @override
  Future<Uri?> create({required String name, required String type}) async {
    final uri = await _channel
        .invokeMethod<String>('create', {'name': name, 'type': type});
    return uri == null ? null : Uri.parse(uri);
  }

  @override
  Future<void> discard(Uri created) =>
      _channel.invokeMethod<void>('discard', {'uri': '$created'});
}

/// Plugins, for the other platforms, where the share sheet also opens and
/// saves files.
final class PluginDocuments implements IDocuments {
  const PluginDocuments();

  @override
  Future<List<PickedDocument>> pick() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    return [
      if (result != null)
        for (final file in result.files)
          PickedDocument(
            uri: Uri.file(file.path!),
            name: file.name,
            type: 'application/octet-stream',
          ),
    ];
  }

  @override
  Future<List<PickedDocument>> takeInterrupted() async => const [];

  @override
  Future<void> open(File file, {required String name, required String type}) =>
      share(file, name: name, type: type, subject: name);

  @override
  Future<void> share(
    File file, {
    required String name,
    required String type,
    required String subject,
  }) =>
      Share.shareXFiles(
        [XFile(file.path, mimeType: type)],
        fileNameOverrides: [name],
        subject: subject,
      );

  @override
  bool get canCreate => false;

  @override
  Future<Uri?> create({required String name, required String type}) =>
      throw UnsupportedError('Files are saved through the share sheet');

  @override
  Future<void> discard(Uri created) =>
      throw UnsupportedError('Files are saved through the share sheet');
}
