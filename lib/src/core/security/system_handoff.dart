import 'dart:async';

import 'package:flutter/widgets.dart';

/// A moment when Reflect itself opens a system screen: the photo picker, the
/// camera, a file or folder picker, the share sheet, or another app that shows
/// a file. Android pauses the app
/// behind that screen, and an app that locked there would come back without
/// the key or the screen the result was for.
///
/// Leaving the app any other way still locks it, and so does staying behind
/// the system screen for longer than the auto-lock time.
abstract final class SystemHandoff {
  static int _open = 0;

  static bool get isOpen => _open > 0;

  /// Runs [openSystemUi] and completes once the app is back in front. Android
  /// delivers a result just before that, while it is still undecided whether
  /// the app stayed away long enough to lock.
  static Future<T> run<T>(Future<T> Function() openSystemUi) async {
    _open++;
    try {
      final result = await openSystemUi();
      await _inFront();
      return result;
    } finally {
      _open--;
    }
  }

  static Future<void> _inFront() async {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) return;
    final resumed = Completer<void>();
    final listener = AppLifecycleListener(onResume: resumed.complete);
    await resumed.future;
    listener.dispose();
  }
}
