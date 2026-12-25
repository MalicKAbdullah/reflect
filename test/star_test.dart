import 'package:core_theme/core_theme.dart';
import 'package:core_update/core_update.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/store_build.dart';
import 'package:reflect/src/features/entries/models/journal_entry.dart';
import 'package:reflect/src/features/entries/providers/entries_providers.dart';
import 'package:reflect/src/features/settings/screens/settings_screen.dart';
import 'package:reflect/src/features/timeline/screens/timeline_screen.dart';
import 'package:reflect/src/features/timeline/star_ready_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fakes.dart';

const _title = 'Reflect is free, with no ads or tracking.';

const _update = UpdateAvailable(
  UpdateInfo(
    version: '9.9.9',
    notes: '',
    downloadUrl: 'https://example.test/app.apk',
    releaseUrl: 'https://example.test/release',
  ),
);

final class _Updates implements IUpdateService {
  _Updates(this.result);

  final UpdateCheck result;

  @override
  Future<UpdateCheck> check() async => result;

  @override
  Future<bool> openDownload(UpdateInfo info) async => true;
}

final class _Entries extends EntriesNotifier {
  _Entries(this._entries);

  final List<JournalEntry> _entries;

  @override
  Future<List<JournalEntry>> build() async => _entries;
}

/// One entry a day, newest first, with these moods.
List<JournalEntry> _days(List<int> moods) => [
      for (final (i, mood) in moods.indexed)
        JournalEntry(
          id: '$i',
          body: 'Words',
          mood: mood,
          createdAt: DateTime(2026, 7, 3 - i, 9),
          updatedAt: DateTime(2026, 7, 3 - i, 9),
        ),
    ];

void main() {
  late List<Uri> opened;

  Future<ProviderContainer> start(
    WidgetTester tester, {
    required List<JournalEntry> entries,
    UpdateCheck update = const UpToDate(),
    Widget home = const TimelineScreen(),
  }) async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Reflect',
      packageName: 'reflect',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    opened = [];
    tester.view.devicePixelRatio = 1;
    // Tall so that every row is built.
    tester.view.physicalSize = const Size(800, 4000);
    addTearDown(tester.view.reset);
    final appearance = await AppearanceController.load();
    final container = ProviderContainer(
      overrides: [
        secureStorageProvider.overrideWithValue(FakeSecureStorage()),
        fileStoreProvider.overrideWithValue(InMemoryFileStore()),
        biometricAuthProvider
            .overrideWithValue(FakeBiometricAuth(available: false)),
        clockProvider.overrideWithValue(FixedClock(DateTime(2026, 7, 3, 12))),
        entriesProvider.overrideWith(() => _Entries(entries)),
        updateServiceProvider.overrideWithValue(_Updates(update)),
        appearanceProvider.overrideWithValue(appearance),
        starPromptProvider.overrideWith(
          (_) => fakeStarPrompt(
            installedAt: DateTime(2000),
            launch: (link) async {
              opened.add(link);
              return true;
            },
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: home),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  group('the star card', () {
    testWidgets('shows after writing on several days', (tester) async {
      final container = await start(tester, entries: _days([4, 1, 3]));
      expect(container.read(starReadyProvider), isTrue);
      expect(find.text(_title), findsOneWidget);
    });

    testWidgets('waits for several days, not several entries', (tester) async {
      final day = _days([4]).single;
      await start(tester, entries: [day, day.copyWith(), day.copyWith()]);
      expect(find.text(_title), findsNothing);
    });

    for (final mood in [1, 2]) {
      testWidgets('stays away when the newest entry has mood $mood',
          (tester) async {
        await start(tester, entries: _days([mood, 5, 5, 5]));
        expect(find.text(_title), findsNothing);
      });
    }

    testWidgets('is not in an empty journal', (tester) async {
      final container = await start(tester, entries: []);
      expect(container.read(starReadyProvider), isFalse);
      expect(find.text(_title), findsNothing);
    });

    testWidgets('gives way to the update banner', (tester) async {
      await start(tester, entries: _days([4, 4, 4]), update: _update);
      // A store build has no banner to yield to.
      expect(find.text(_title), kStoreBuild ? findsOneWidget : findsNothing);
      if (!kStoreBuild) {
        await tester.tap(find.text('Remind later'));
        await tester.pumpAndSettle();
        expect(find.text(_title), findsOneWidget);
      }
    });
  });

  testWidgets('Settings has the row, opening this repository', (tester) async {
    await start(tester, entries: [], home: const SettingsScreen());
    await tester.tap(find.text('Star on GitHub'));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://github.com/MalicKAbdullah/reflect')]);
  });
}
