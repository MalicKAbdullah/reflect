import 'package:core_update/core_update.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/core/router/app_router.dart';
import 'package:reflect/src/core/store_build.dart';

import '../support/app_harness.dart';

/// Run plain, and with `--dart-define=OFFLYNE_STORE=fdroid`.
void main() {
  testWidgets("Settings opens What's new, above the update check",
      (tester) async {
    final app = AppHarness(tester);
    await app.start();
    await app.go(AppRoutes.settings);

    final row = find.text("What's new");
    expect(find.text('Changes in each version'), findsOneWidget);
    if (!kStoreBuild) {
      expect(
        tester.getTopLeft(row).dy,
        lessThan(tester.getTopLeft(find.text('Check for updates')).dy),
      );
    }

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(WhatsNewScreen), findsOneWidget);
    expect(find.text('Version 1.17.0'), findsOneWidget);
    expect(find.text('Version 1.16.0'), findsOneWidget);
    expect(find.text("What's new page"), findsOneWidget);
    expect(find.text('Entry dates'), findsOneWidget);
  });
}
