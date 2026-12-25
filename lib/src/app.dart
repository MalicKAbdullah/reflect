import 'dart:async';

import 'package:core_theme/core_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/router/app_router.dart';
import 'package:reflect/src/core/security/inactivity_locker.dart';
import 'package:reflect/src/features/auth/providers/auth_providers.dart';
import 'package:reflect/src/features/handoff/handoff_resumer.dart';
import 'package:reflect/src/features/reminders/providers/reminder_providers.dart';

class ReflectApp extends ConsumerWidget {
  const ReflectApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Touch the reminder provider so a stored daily reminder is
    // rescheduled on every app start.
    ref.watch(dailyReminderProvider);
    final router = ref.watch(appRouterProvider);
    ref.listen(sessionProvider, (_, status) {
      // The one-time recovery offer comes first and notifies when it is done.
      if (status == AuthStatus.unlocked &&
          !ref.read(sessionProvider.notifier).recoveryOfferDue) {
        unawaited(ref.read(handoffResumerProvider).resume());
      }
    });
    final appearance = ref.watch(appearanceProvider);
    return ListenableBuilder(
      listenable: appearance,
      builder: (context, _) => MaterialApp.router(
        title: 'Reflect',
        theme: AppTheme.build(Brightness.light, accent: AppAccents.reflect),
        darkTheme: AppTheme.build(Brightness.dark, accent: AppAccents.reflect),
        themeMode: appearance.mode,
        routerConfig: router,
        debugShowCheckedModeBanner: false,
        builder: (context, child) =>
            InactivityLocker(child: child ?? const SizedBox.shrink()),
      ),
    );
  }
}
