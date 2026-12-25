import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/features/entries/models/mood.dart';
import 'package:reflect/src/features/entries/providers/entries_providers.dart';

/// How many different days of writing show that someone keeps this journal.
const int _daysOfWriting = 3;

/// Whether Reflect is doing its job and the Timeline has nothing else to say:
/// there are entries on several days, the newest is not about a bad day, and
/// no update banner shows. False while any of that is still being read.
final starReadyProvider = Provider<bool>((ref) {
  final entries = ref.watch(entriesProvider).valueOrNull;
  final update = ref.watch(updateCheckProvider);
  final updateDismissed = ref.watch(updateDismissedProvider);
  return entries != null &&
      {for (final e in entries) e.localDate}.length >= _daysOfWriting &&
      // Newest first.
      !Mood.isLow(entries.first.mood) &&
      // While the check is still out, its banner may yet take the place.
      !update.isLoading &&
      (update.valueOrNull == null || updateDismissed);
});
