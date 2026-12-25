import 'package:core_update/core_update.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/features/entries/models/journal_entry.dart';
import 'package:reflect/src/features/entries/providers/entries_providers.dart';
import 'package:reflect/src/features/settings/screens/settings_screen.dart';
import 'package:reflect/src/features/timeline/screens/timeline_screen.dart';

import '../fakes/fakes.dart';

const _info = UpdateInfo(
  version: '9.9.9',
  notes: '',
  downloadUrl: 'https://example.com/reflect.apk',
  releaseUrl: 'https://example.com/release',
);

final class _FakeUpdates implements IUpdateService {
  _FakeUpdates(this.result);

  final UpdateCheck result;
  final opened = <UpdateInfo>[];

  @override
  Future<UpdateCheck> check() async => result;

  @override
  Future<bool> openDownload(UpdateInfo info) async {
    opened.add(info);
    return true;
  }
}

final class _FakeEntries extends EntriesNotifier {
  @override
  Future<List<JournalEntry>> build() async => [
        JournalEntry(
          id: 'a',
          title: 'Morning pages',
          body: 'Some reflective words',
          mood: 4,
          tags: const [],
          createdAt: DateTime(2026, 7, 3, 9),
          updatedAt: DateTime(2026, 7, 3, 9),
        ),
      ];
}

List<Override> _overrides(IUpdateService updates) => [
      secureStorageProvider.overrideWithValue(FakeSecureStorage()),
      clockProvider.overrideWithValue(FixedClock(DateTime(2026, 7, 3))),
      updateServiceProvider.overrideWithValue(updates),
      starPromptProvider.overrideWith((_) => fakeStarPrompt()),
    ];

void main() {
  group('automatic check on open', () {
    Future<void> pumpTimeline(WidgetTester tester, UpdateCheck result) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 3000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ..._overrides(_FakeUpdates(result)),
            entriesProvider.overrideWith(_FakeEntries.new),
          ],
          child: const MaterialApp(home: TimelineScreen()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows the banner when an update is available', (tester) async {
      await pumpTimeline(tester, const UpdateAvailable(_info));
      expect(find.byType(UpdateBanner), findsOneWidget);
      expect(find.text('Update v9.9.9 is here'), findsOneWidget);
    });

    for (final result in <UpdateCheck>[
      const UpToDate(),
      const UpdateCheckFailed('No internet connection.'),
    ]) {
      testWidgets('stays silent on ${result.runtimeType}', (tester) async {
        await pumpTimeline(tester, result);
        expect(find.text('Morning pages'), findsOneWidget);
        expect(find.byType(UpdateBanner), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
      });
    }

    test('provider maps only UpdateAvailable to an update', () async {
      Future<UpdateInfo?> run(UpdateCheck r) async {
        final c = ProviderContainer(overrides: _overrides(_FakeUpdates(r)));
        addTearDown(c.dispose);
        return c.read(updateCheckProvider.future);
      }

      expect(await run(const UpdateAvailable(_info)), _info);
      expect(await run(const UpToDate()), isNull);
      expect(await run(const UpdateCheckFailed('x')), isNull);
    });
  });

  group('Check now', () {
    Future<_FakeUpdates> tapCheckNow(
      WidgetTester tester,
      UpdateCheck result,
    ) async {
      final updates = _FakeUpdates(result);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(updates),
          child: const MaterialApp(home: Scaffold(body: UpdateSection())),
        ),
      );
      await tester.tap(find.text('Check now'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return updates;
    }

    testWidgets('says the app is up to date', (tester) async {
      await tapCheckNow(tester, const UpToDate());
      expect(find.text("You're on the latest version."), findsOneWidget);
    });

    testWidgets('shows why the check failed', (tester) async {
      await tapCheckNow(
        tester,
        const UpdateCheckFailed('No internet connection.'),
      );
      expect(
        find.text("Couldn't check for updates. No internet connection."),
        findsOneWidget,
      );
      expect(find.text('Update'), findsNothing);
    });

    testWidgets('offers to install an available update', (tester) async {
      final updates = await tapCheckNow(tester, const UpdateAvailable(_info));
      expect(find.text('Version 9.9.9 is available.'), findsOneWidget);
      await tester.tap(find.text('Update'));
      expect(updates.opened, [_info]);
    });
  });
}
