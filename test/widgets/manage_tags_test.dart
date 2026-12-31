import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/router/app_router.dart';
import 'package:reflect/src/features/entries/models/entry_draft.dart';
import 'package:reflect/src/features/tags/screens/tag_timeline_screen.dart';

import '../support/app_harness.dart';

void main() {
  Future<AppHarness> openTags(WidgetTester tester) async {
    final app = AppHarness(tester);
    await app.start(
      entries: [
        entry('a', title: 'First', tags: ['work', 'calm']),
        entry('b', title: 'Second', tags: ['work']),
        entry('c', title: 'Third', tags: ['job']),
      ],
    );
    await app.go(AppRoutes.settings);
    await app.tapText('Tags');
    return app;
  }

  Finder action(String tag, String tooltip) => find.descendant(
        of: find.widgetWithText(ListTile, tag),
        matching: find.byTooltip(tooltip),
      );

  Future<Map<String, List<String>>> storedTags(AppHarness app) async => {
        for (final e in await app.stored()) e.id: e.tags,
      };

  Future<void> rename(AppHarness app, String tag, String to) async {
    await app.tap(action(tag, 'Rename'));
    await app.tester.enterText(find.byType(TextField), to);
    await app.tapText('Rename');
  }

  testWidgets('renaming a tag renames it on every entry that has it',
      (tester) async {
    final app = await openTags(tester);
    await rename(app, 'work', '  Office ');
    expect(find.text('Renamed on 2 entries'), findsOneWidget);
    expect(await storedTags(app), {
      'a': ['calm', 'office'],
      'b': ['office'],
      'c': ['job'],
    });
  });

  testWidgets('renaming onto another tag merges them without doubling',
      (tester) async {
    final app = await openTags(tester);
    await rename(app, 'work', 'calm');
    expect(await storedTags(app), {
      'a': ['calm'],
      'b': ['calm'],
      'c': ['job'],
    });
    expect(find.text('2 entries'), findsOneWidget);
  });

  testWidgets('cancelling, or keeping the name, changes no entry',
      (tester) async {
    final app = await openTags(tester);
    final writes = app.journal.writeCount;
    await app.tap(action('work', 'Rename'));
    await app.tapText('Cancel');
    await rename(app, 'work', ' WORK ');
    await rename(app, 'work', '   ');
    await app.tap(action('work', 'Remove'));
    await app.tapText('Cancel');
    expect(app.journal.writeCount, writes);
  });

  testWidgets('removing a tag keeps the entries', (tester) async {
    final app = await openTags(tester);
    await app.tap(action('work', 'Remove'));
    expect(
      find.textContaining('will be removed from 2 entries'),
      findsOneWidget,
    );
    await app.tapText('Remove');
    expect(await storedTags(app), {
      'a': ['calm'],
      'b': <String>[],
      'c': ['job'],
    });
    expect(find.text('work'), findsNothing);
  });

  testWidgets('unsaved writing does not bring a renamed or removed tag back',
      (tester) async {
    final app = await openTags(tester);
    final drafts = app.container.read(draftsProvider)
      ..update(
        'a',
        const EntryDraft(body: 'Edited', tags: ['work', 'calm', 'new-one']),
      )
      ..update('new', const EntryDraft(body: 'Fresh', tags: ['work']));

    await rename(app, 'work', 'office');
    expect(drafts['a']!.tags, ['calm', 'new-one', 'office']);
    expect(drafts['new']!.tags, ['office']);
    await app.tap(action('office', 'Remove'));
    await app.tapText('Remove');
    expect(drafts['a']!.tags, ['calm', 'new-one']);
    expect(drafts['new']!.tags, isEmpty);
    expect(drafts['new']!.body, 'Fresh');

    // And what is on disk says the same.
    app.session.lock();
    await app.settle();
    await app.unlock(testPin);
    expect(app.container.read(draftsProvider)['new']!.tags, isEmpty);
  });

  for (final tag in ['work/life', '100%', 'why?', '#1', '50%25', '..']) {
    testWidgets('the tag "$tag" can be opened', (tester) async {
      final app = AppHarness(tester);
      await app.start(entries: [
        entry('a', title: 'First', tags: [tag])
      ]);
      await app.go(AppRoutes.settings);
      await app.tapText('Tags');
      await app.tapText(tag);
      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: find.byType(TagTimelineScreen),
          matching: find.text('First'),
        ),
        findsOneWidget,
      );
    });
  }
}
