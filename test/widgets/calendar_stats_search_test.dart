import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:reflect/src/core/router/app_router.dart';
import 'package:reflect/src/features/entries/screens/entry_view_screen.dart';
import 'package:reflect/src/features/search/widgets/highlighted_snippet.dart';
import 'package:reflect/src/features/stats/widgets/mood_trend_chart.dart';
import 'package:reflect/src/features/tags/screens/tag_timeline_screen.dart';

import '../support/app_harness.dart';

void main() {
  group('calendar', () {
    // The calendar opens on the device's own today.
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 9);
    final lastMonth = DateTime(now.year, now.month - 1, 15, 9);
    String heading(DateTime month) => DateFormat.yMMMM().format(month);

    Future<AppHarness> openCalendar(WidgetTester tester) async {
      final app = AppHarness(tester);
      await app.start(
        entries: [
          entry('a', title: 'Today it was', tags: ['walk'], at: today),
          entry('b', title: 'Earlier on', at: lastMonth),
        ],
      );
      await app.go(AppRoutes.calendar);
      return app;
    }

    testWidgets('opens on today and lists its entries', (tester) async {
      await openCalendar(tester);
      expect(find.text(heading(today)), findsOneWidget);
      expect(find.text('Today it was'), findsOneWidget);
      expect(find.text('Earlier on'), findsNothing);
    });

    testWidgets('other months and days show their own entries', (tester) async {
      final app = await openCalendar(tester);
      await app.tap(find.byTooltip('Previous month'));
      expect(find.text(heading(lastMonth)), findsOneWidget);
      expect(find.text('Today it was'), findsNothing);
      await app.tapText('15');
      expect(find.text('Earlier on'), findsOneWidget);
      await app.tapText('14');
      expect(find.text('No entries this day.'), findsOneWidget);
      await app.tap(find.byTooltip('Next month'));
      await app.tap(find.byTooltip('Next month'));
      expect(
        find.text(heading(DateTime(now.year, now.month + 1))),
        findsOneWidget,
      );
    });

    testWidgets('an entry and its tag open from the day', (tester) async {
      final app = await openCalendar(tester);
      await app.tapText('walk');
      expect(find.byType(TagTimelineScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await app.settle();
      await app.tapText('Today it was');
      expect(find.byType(EntryViewScreen), findsOneWidget);
    });
  });

  group('stats', () {
    testWidgets('says there is nothing to chart in an empty journal',
        (tester) async {
      final app = AppHarness(tester);
      await app.start();
      await app.go(AppRoutes.stats);
      expect(find.text('Nothing to chart yet'), findsOneWidget);
    });

    testWidgets('counts words, entries, streaks and the writing goal',
        (tester) async {
      final app = AppHarness(tester);
      DateTime daysAgo(int n) =>
          DateTime(testNow.year, testNow.month, testNow.day - n, 9);
      await app.start(
        entries: [
          entry('a', body: 'one two three four', mood: 5, at: daysAgo(0)),
          entry('b', body: 'one two', mood: 1, at: daysAgo(1)),
          for (var i = 5; i < 8; i++)
            entry('$i', body: 'one two', at: daysAgo(i)),
        ],
      );
      await app.go(AppRoutes.settings);
      await app.tapText('Daily writing goal');
      await app.tapText('Write 1 entry a day');
      await app.go(AppRoutes.stats);

      expect(find.text('12'), findsOneWidget);
      expect(find.text('5 entries in total'), findsOneWidget);
      expect(find.text('2 days'), findsOneWidget, reason: 'current streak');
      expect(find.text('3 days'), findsOneWidget, reason: 'longest streak');
      expect(find.text('Goal met'), findsOneWidget);
      expect(find.text('5'), findsWidgets);
      expect(find.byType(MoodTrendChart), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('search', () {
    /// The highlighted parts of every snippet.
    List<String?> marked(WidgetTester tester) {
      final marked = <String?>[];
      for (final text in tester.widgetList<RichText>(
        find.descendant(
          of: find.byType(HighlightedSnippet),
          matching: find.byType(RichText),
        ),
      )) {
        text.text.visitChildren((span) {
          if (span is TextSpan && span.style?.backgroundColor != null) {
            marked.add(span.text);
          }
          return true;
        });
      }
      return marked;
    }

    Future<AppHarness> search(
      WidgetTester tester,
      String query, {
      required String body,
      String title = 'Morning',
    }) async {
      final app = AppHarness(tester);
      await app.start(
        entries: [
          entry('a', title: title, body: body, tags: ['health'])
        ],
      );
      await app.open(AppRoutes.search);
      await tester.enterText(find.byType(TextField), query);
      await app.settle();
      return app;
    }

    testWidgets('finds entries by the start of a word and opens them',
        (tester) async {
      final app = await search(tester, 'medit', body: 'A long **meditation**');
      expect(find.byType(HighlightedSnippet), findsNWidgets(2));
      await app.tap(find.byType(HighlightedSnippet).first);
      expect(find.byType(EntryViewScreen), findsOneWidget);
    });

    testWidgets('finds tags, and says when nothing matches', (tester) async {
      final app = await search(tester, 'heal', body: 'Ran');
      expect(find.byType(HighlightedSnippet), findsWidgets);
      await tester.enterText(find.byType(TextField), 'absent');
      await app.settle();
      expect(find.text('No entries match'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '  ');
      await app.settle();
      expect(find.text('Search your journal'), findsWidgets);
      expect(find.byType(HighlightedSnippet), findsNothing);
    });

    testWidgets('an entry without a title is listed', (tester) async {
      await search(tester, 'ran', body: 'Ran', title: '');
      expect(find.text('Untitled'), findsOneWidget);
    });

    // A match far into a long unspaced run is cut mid-run, where an emoji is
    // two code units.
    for (final lead in ['', 'a']) {
      testWidgets('a match after a run of emoji is shown (${lead.length})',
          (tester) async {
        await search(
          tester,
          'needle',
          body: '$lead${'😀' * 40}.needle',
          title: '',
        );
        expect(tester.takeException(), isNull);
        expect(marked(tester), ['needle']);
      });
    }

    testWidgets(
        'a match after letters that change length in lower case is '
        'marked', (tester) async {
      await search(tester, 'end', body: '${'İ' * 30} end', title: '');
      expect(tester.takeException(), isNull);
      expect(marked(tester), ['end']);
    });
  });
}
