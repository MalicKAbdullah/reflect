import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/security/foreground_work.dart';
import 'package:reflect/src/core/security/system_handoff.dart';
import 'package:reflect/src/features/auth/providers/auth_providers.dart';
import 'package:reflect/src/features/settings/providers/settings_providers.dart';

/// Locks the session when the app is backgrounded, except for a
/// [SystemHandoff], or after a period of user inactivity without
/// [ForegroundWork].
/// Any pointer event resets the inactivity timer.
class InactivityLocker extends ConsumerStatefulWidget {
  const InactivityLocker({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<InactivityLocker> createState() => _InactivityLockerState();
}

class _InactivityLockerState extends ConsumerState<InactivityLocker>
    with WidgetsBindingObserver {
  Timer? _inactivityTimer;

  /// When a hand-off sent the app to the background. The timer alone cannot
  /// bound that: it stands still while the phone sleeps.
  DateTime? _handedOffAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _inactivityTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused when SystemHandoff.isOpen:
        _handedOffAt = ref.read(clockProvider).now();
      case AppLifecycleState.paused || AppLifecycleState.detached:
        _lock();
      case AppLifecycleState.resumed:
        final since = _handedOffAt;
        _handedOffAt = null;
        if (since == null) return;
        final away = ref.read(clockProvider).now().difference(since);
        if (away >= ref.read(autoLockProvider)) _lock();
      case AppLifecycleState.inactive || AppLifecycleState.hidden:
        break;
    }
  }

  void _lock() {
    _inactivityTimer?.cancel();
    ref.read(sessionProvider.notifier).lock();
  }

  void _onIdle() {
    if (ref.read(foregroundWorkProvider).isRunning) {
      _resetTimer();
    } else {
      _lock();
    }
  }

  void _resetTimer() {
    _inactivityTimer?.cancel();
    if (ref.read(sessionProvider) != AuthStatus.unlocked) return;
    _inactivityTimer = Timer(ref.read(autoLockProvider), _onIdle);
  }

  @override
  Widget build(BuildContext context) {
    // (Re)arm the timer whenever the session unlocks or the timeout changes.
    ref.listen(sessionProvider, (_, __) => _resetTimer());
    ref.listen(autoLockProvider, (_, __) => _resetTimer());

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _resetTimer(),
      onPointerMove: (_) => _resetTimer(),
      onPointerSignal: (_) => _resetTimer(),
      child: widget.child,
    );
  }
}
