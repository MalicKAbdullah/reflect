import 'package:flutter/foundation.dart';

/// What the editor holds for an entry that has not been saved.
@immutable
final class EntryDraft {
  const EntryDraft({
    this.title = '',
    this.body = '',
    this.mood = 3,
    this.tags = const [],
    this.photoIds = const [],
  });

  factory EntryDraft.fromJson(Map<String, dynamic> json) => EntryDraft(
        title: json['title'] as String,
        body: json['body'] as String,
        mood: json['mood'] as int,
        tags: (json['tags'] as List).cast<String>(),
        photoIds: (json['photoIds'] as List).cast<String>(),
      );

  final String title;
  final String body;
  final int mood;
  final List<String> tags;
  final List<String> photoIds;

  EntryDraft withPhoto(String id) => EntryDraft(
        title: title,
        body: body,
        mood: mood,
        tags: tags,
        photoIds: [...photoIds, id],
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'body': body,
        'mood': mood,
        'tags': tags,
        'photoIds': photoIds,
      };

  @override
  bool operator ==(Object other) =>
      other is EntryDraft &&
      other.title == title &&
      other.body == body &&
      other.mood == mood &&
      listEquals(other.tags, tags) &&
      listEquals(other.photoIds, photoIds);

  @override
  int get hashCode => Object.hash(
        title,
        body,
        mood,
        Object.hashAll(tags),
        Object.hashAll(photoIds),
      );
}
