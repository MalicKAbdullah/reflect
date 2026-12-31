import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/router/app_router.dart';
import 'package:reflect/src/features/auth/providers/auth_providers.dart';

import '../support/app_harness.dart';

final _shownKey = find.byKey(const ValueKey('recovery-key-text'));

void main() {
  /// Creates a recovery key from Settings and returns what the screen shows.
  Future<String> newKey(AppHarness app, {bool replacing = false}) async {
    await app.go(AppRoutes.settings);
    await app.tapText('Recovery key');
    await app.tester.enterText(find.byType(TextField).last, testPin);
    await app.tapText('Confirm');
    if (replacing) {
      expect(find.text('Replace your recovery key?'), findsOneWidget);
      await app.tapText('Create new key');
    }
    await app.settleUntil(() => _shownKey.evaluate().isNotEmpty);
    final key = app.tester.widget<SelectableText>(_shownKey).data!;
    await app.tap(find.byType(Checkbox));
    await app.tapText('Done');
    return key;
  }

  Future<void> forgot(
    AppHarness app, {
    required String key,
    required String password,
    String? confirm,
  }) async {
    await app.type('Recovery key', key);
    await app.type('New password (6+ characters)', password);
    await app.type('Confirm new password', confirm ?? password);
    await app.tapText('Reset and unlock');
  }

  Future<void> lockAndForget(AppHarness app) async {
    app.session.lock();
    await app.settle();
    await app.tapText('Forgot password?');
  }

  testWidgets(
      'a forgotten password is reset with the recovery key, and the '
      'journal is still there', (tester) async {
    final app = AppHarness(tester);
    await app.start(entries: [entry('a', title: 'Kept')]);
    final key = await newKey(app);
    await lockAndForget(app);

    await forgot(app, key: 'short', password: 'new-password');
    expect(find.textContaining('A recovery key has'), findsOneWidget);
    await forgot(app, key: key, password: 'tiny');
    expect(
      find.text('New password must be at least 6 characters'),
      findsOneWidget,
    );
    await forgot(app, key: key, password: 'new-password', confirm: 'other-one');
    expect(find.text('New passwords do not match'), findsOneWidget);
    expect(app.status, AuthStatus.locked);

    // Typed without the dashes and in lower case.
    await forgot(
      app,
      key: key.replaceAll('-', '').toLowerCase(),
      password: 'new-password',
    );
    await app.settleUntil(() => app.status == AuthStatus.unlocked);
    expect(find.text('Kept'), findsOneWidget);
    expect((await app.stored('new-password')).single.title, 'Kept');
  });

  testWidgets(
      'wrong recovery keys count toward the lockout, and only the '
      'newest key works', (tester) async {
    final app = AppHarness(tester);
    await app.start(entries: [entry('a', title: 'Kept')]);
    final old = await newKey(app);
    final current = await newKey(app, replacing: true);
    expect(current, isNot(old));
    await lockAndForget(app);

    for (var i = 1; i <= 5; i++) {
      final errors = find.textContaining('That recovery key is not right');
      await forgot(app, key: old, password: 'new-password$i');
      await app.settleUntil(() => errors.evaluate().isNotEmpty);
    }
    expect(find.textContaining('Try again in'), findsOneWidget);
    await forgot(app, key: current, password: 'new-password');
    expect(find.textContaining('Too many attempts'), findsOneWidget);
    expect(app.status, AuthStatus.locked);
    expect((await app.stored()).single.title, 'Kept');

    await app.tapText('Back to unlock');
    expect(find.text('Unlock'), findsOneWidget);
  });

  testWidgets('without a recovery key the screen says so and offers no form',
      (tester) async {
    final app = AppHarness(tester);
    await app.start();
    await lockAndForget(app);
    expect(find.textContaining('No recovery key was set up'), findsOneWidget);
    expect(find.text('Reset and unlock'), findsNothing);
  });

  testWidgets(
      'a first password is followed by the offer of a recovery key, '
      'once', (tester) async {
    final app = AppHarness(tester);
    await app.start(pin: null);
    await app.type('Password', testPin);
    await app.type('Confirm password', testPin);
    await app.tapText('Create password');
    await app.tapText('Create recovery key');
    await app.settleUntil(() => _shownKey.evaluate().isNotEmpty);
    await app.tap(find.byType(Checkbox));
    await app.tapText('Done');
    expect(find.text('Your journal is a private space.'), findsOneWidget);

    app.session.lock();
    await app.settle();
    await app.unlock(testPin);
    expect(find.text('Set up a recovery key'), findsNothing);
  });

  testWidgets('declining the offer is remembered', (tester) async {
    final app = AppHarness(tester);
    await app.start(pin: null);
    await app.type('Password', testPin);
    await app.type('Confirm password', testPin);
    await app.tapText('Create password');
    await app.tapText('Not now — I can do this in Settings');
    app.session.lock();
    await app.settle();
    await app.unlock(testPin);
    expect(find.text('Set up a recovery key'), findsNothing);
    expect(
      await app.container.read(pinAuthServiceProvider).hasRecoveryKey(),
      isFalse,
    );
  });

  testWidgets(
      'a lock while the key is being made offers one again, rather '
      'than keeping a key nobody saw', (tester) async {
    final app = AppHarness(tester);
    await app.start(entries: [entry('a', title: 'Kept')]);
    final made = app.session.createRecoveryKey();
    app.session.lock();
    String? key = 'unset';
    made.then((k) => key = k).ignore();
    await app.settleUntil(() => key != 'unset');

    expect(key, isNull);
    await app.unlock(testPin);
    expect(find.text('Set up a recovery key'), findsOneWidget);
  });
}
