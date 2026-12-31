import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/router/app_router.dart';
import 'package:reflect/src/features/attachments/services/photo_cipher.dart';
import 'package:reflect/src/features/auth/providers/auth_providers.dart';
import 'package:reflect/src/features/auth/services/pin_auth_service.dart';
import 'package:reflect/src/features/entries/models/entry_draft.dart';
import 'package:reflect/src/features/settings/screens/change_pin_screen.dart';

import '../support/app_harness.dart';

const _newPin = 'new-password';
final _jpeg = Uint8List.fromList([1, 2, 3, 4]);

void main() {
  /// A journal with two photos, on the change-password screen.
  Future<AppHarness> openScreen(
    WidgetTester tester, {
    bool fingerprint = false,
  }) async {
    final app = AppHarness(tester);
    app.biometric.available = fingerprint;
    await app.start(
      entries: [
        entry('a', title: 'Kept', photoIds: ['p1', 'p2']),
      ],
    );
    await tester.runAsync(() async {
      for (final id in ['p1', 'p2']) {
        await app.photos.write(
          id,
          await const PhotoCipher()
              .encrypt(_jpeg, app.session.dataKey, app.session.salt),
        );
      }
    });
    if (fingerprint) {
      await tester.runAsync(
        () => app.container
            .read(biometricUnlockServiceProvider)
            .enable(app.session.dataKey),
      );
      app.session.lock();
      await app.settle();
      app.session.unlockWithBiometrics().ignore();
      await app.settle();
    }
    await app.go(AppRoutes.settings);
    await app.tapText('Change password');
    return app;
  }

  Future<void> submit(
    AppHarness app, {
    String? current = testPin,
    String newPin = _newPin,
    String? confirm,
  }) async {
    if (current != null) await app.type('Current password', current);
    await app.type('New password (6+ characters)', newPin);
    await app.type('Confirm new password', confirm ?? newPin);
    await app.tap(find.widgetWithText(FilledButton, 'Change password'));
  }

  Future<void> expectEverythingUnder(AppHarness app, String pin) async {
    expect((await app.stored(pin)).single.title, 'Kept');
    final key = await app.keyFor(pin);
    for (final id in ['p1', 'p2']) {
      expect(
        await app.tester.runAsync(
          () => const PhotoCipher().decrypt(app.photos.files[id]!, key),
        ),
        _jpeg,
        reason: 'photo $id cannot be opened any more',
      );
    }
  }

  testWidgets('a new password re-secures the journal, photos and drafts',
      (tester) async {
    final app = await openScreen(tester);
    app.container
        .read(draftsProvider)
        .update('new', const EntryDraft(body: 'Half a thought'));
    await submit(app);

    expect(find.byType(ChangePinScreen), findsNothing);
    await expectEverythingUnder(app, _newPin);

    app.session.lock();
    await app.settle();
    await app.unlock(testPin);
    expect(app.status, AuthStatus.locked, reason: 'the old password is gone');
    await app.unlock(_newPin);
    expect(app.status, AuthStatus.unlocked);
    expect(app.container.read(draftsProvider)['new']!.body, 'Half a thought');
  });

  testWidgets(
      'a password that is short, mistyped or not the current one '
      'changes nothing', (tester) async {
    final app = await openScreen(tester);
    await submit(app, newPin: 'short');
    expect(
      find.text('New password must be at least 6 characters'),
      findsOneWidget,
    );
    await submit(app, confirm: 'new-passwore');
    expect(find.text('New passwords do not match'), findsOneWidget);
    await submit(app, current: '999999');
    expect(find.text('Current password is incorrect'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await submit(app, current: '999999');
    }
    await submit(app);
    expect(find.textContaining('Too many attempts'), findsOneWidget);
    await expectEverythingUnder(app, testPin);
  });

  testWidgets('a recovery key is replaced and the new one shown',
      (tester) async {
    final app = await openScreen(tester);
    final old = await tester.runAsync(() => app.session.createRecoveryKey());
    await submit(app);
    final key = find.byKey(const ValueKey('recovery-key-text'));
    await app.settleUntil(() => key.evaluate().isNotEmpty);

    final shown = tester.widget<SelectableText>(key);
    expect(shown.data, isNot(old));
    await app.tap(find.byType(Checkbox));
    await app.tapText('Done');
    expect(find.byType(ChangePinScreen), findsNothing);

    final reset = await tester.runAsync(
      () => app.container.read(pinAuthServiceProvider).resetPinWithRecoveryKey(
            recoveryKey: shown.data!,
            newPin: 'third-one',
          ),
    );
    expect(reset, isA<UnlockSuccess>());
    expect((await app.stored('third-one')).single.title, 'Kept');
  });

  testWidgets(
      'with a fingerprint session, a fingerprint stands in for the '
      'current password', (tester) async {
    final app = await openScreen(tester, fingerprint: true);
    expect(find.text('Current password'), findsNothing);

    app.biometric.authenticates = false;
    await submit(app, current: null);
    expect(find.text('Fingerprint not confirmed'), findsOneWidget);
    await expectEverythingUnder(app, testPin);

    app.biometric.authenticates = true;
    await submit(app, current: null);
    await expectEverythingUnder(app, _newPin);
  });

  for (final fingerprint in [false, true]) {
    testWidgets(
        'a lock while the photos are re-secured loses none of them and stays '
        'locked (${fingerprint ? 'fingerprint' : 'password'} session)',
        (tester) async {
      final app = await openScreen(tester, fingerprint: fingerprint);
      app.photos.onRead = (_) async {
        app.photos.onRead = null;
        app.session.lock();
      };
      await submit(app, current: fingerprint ? null : testPin);

      expect(app.status, AuthStatus.locked);
      await expectEverythingUnder(app, _newPin);
    });
  }

  testWidgets(
      'a recovery key that a lock kept from being shown is offered '
      'again', (tester) async {
    final app = await openScreen(tester);
    await tester.runAsync(() => app.session.createRecoveryKey());
    app.photos.onRead = (_) async {
      app.photos.onRead = null;
      app.session.lock();
    };
    await submit(app);

    await app.unlock(_newPin);
    expect(find.text('Set up a recovery key'), findsOneWidget);
  });

  testWidgets(
      'the screen cannot be left, nor the app idle-lock, while the '
      'change is under way', (tester) async {
    final app = await openScreen(tester);
    final hold = Completer<void>();
    app.photos.onRead = (_) => hold.future;
    await submit(app);

    await tester.binding.handlePopRoute();
    await app.settle();
    expect(find.byType(ChangePinScreen), findsOneWidget);
    await tester.pump(const Duration(minutes: 10));
    expect(app.status, AuthStatus.unlocked);

    app.photos.onRead = null;
    hold.complete();
    await app.settle();
    expect(find.byType(ChangePinScreen), findsNothing);
    await expectEverythingUnder(app, _newPin);
  });
}
