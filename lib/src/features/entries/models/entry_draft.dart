import 'package:flutter/foundation.dart';
import 'package:reflect/src/features/attachments/models/entry_file.dart';

/// What the editor holds for an entry that has not been saved.
@immutable
final class EntryDraft {
  const EntryDraft({
    this.title = '',
    this.body = '',
    this.mood = 3,
    this.tags = const [],
    this.photoIds = const [],
    this.files = const [],
    this.date,
  });

  factory EntryDraft.fromJson(Map<String, dynamic> json) => EntryDraft(
        title: json['title'] as String,
        body: json['body'] as String,
        mood: json['mood'] as int,
        tags: (json['tags'] as List).cast<String>(),
        photoIds: (json['photoIds'] as List).cast<String>(),
        // Absent in drafts written before entries had files.
        files: [
          for (final file in json['files'] as List? ?? const [])
            EntryFile.fromJson(file as Map<String, dynamic>),
        ],
        date: switch (json['date']) {
          final String date => DateTime.parse(date),
          _ => null,
        },
      );

  final String title;
  final String body;
  final int mood;
  final List<String> tags;
  final List<String> photoIds;
  final List<EntryFile> files;

  /// The date the user chose, or null while they have not: a saved entry then
  /// keeps its own, and a new one gets the time it is saved.
  final DateTime? date;

  /// Whether there is anything to lose. A mood, tags or a date chosen for an
  /// entry never written are not.
  bool get hasContent =>
      title.trim().isNotEmpty ||
      body.trim().isNotEmpty ||
      photoIds.isNotEmpty ||
      files.isNotEmpty;

  EntryDraft withPhoto(String id) => EntryDraft(
        title: title,
        body: body,
        mood: mood,
        tags: tags,
        photoIds: [...photoIds, id],
        files: files,
        date: date,
      );

  EntryDraft withTags(List<String> tags) => EntryDraft(
        title: title,
        body: body,
        mood: mood,
        tags: tags,
        photoIds: photoIds,
        files: files,
        date: date,
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'body': body,
        'mood': mood,
        'tags': tags,
        'photoIds': photoIds,
        'files': [for (final file in files) file.toJson()],
        if (date case final date?) 'date': date.toIso8601String(),
      };

  @override
  bool operator ==(Object other) =>
      other is EntryDraft &&
      other.title == title &&
      other.body == body &&
      other.mood == mood &&
      listEquals(other.tags, tags) &&
      listEquals(other.photoIds, photoIds) &&
      listEquals(other.files, files) &&
      other.date == date;

  @override
  int get hashCode => Object.hash(
        title,
        body,
        mood,
        Object.hashAll(tags),
        Object.hashAll(photoIds),
        Object.hashAll(files),
        date,
      );
}
