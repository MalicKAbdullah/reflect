import 'dart:convert';

import 'package:flutter/foundation.dart';

/// A file attached to an entry. Its contents are one encrypted file on disk;
/// everything about it, the key included, is only in the encrypted journal.
@immutable
final class EntryFile {
  const EntryFile({
    required this.id,
    required this.name,
    required this.type,
    required this.size,
    required this.key,
  });

  factory EntryFile.fromJson(Map<String, dynamic> json) => EntryFile(
        id: json['id'] as String,
        name: json['name'] as String,
        type: json['type'] as String,
        size: json['size'] as int,
        key: json['key'] as String,
      );

  final String id;
  final String name;

  /// MIME type.
  final String type;

  /// In bytes, unencrypted.
  final int size;

  /// This file's own key, base64. A new password encrypts the journal again
  /// and this key with it, in one write, while the file stays as it is.
  final String key;

  Uint8List get keyBytes => base64Decode(key);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type,
        'size': size,
        'key': key,
      };

  @override
  bool operator ==(Object other) =>
      other is EntryFile &&
      other.id == id &&
      other.name == name &&
      other.type == type &&
      other.size == size &&
      other.key == key;

  @override
  int get hashCode => Object.hash(id, name, type, size, key);
}
