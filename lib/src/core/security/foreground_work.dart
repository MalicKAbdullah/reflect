import 'package:flutter/services.dart';

/// Work on large files that the user started and waits for without touching
/// the screen. Until it is done the idle lock waits and the screen stays on:
/// a phone that falls asleep pauses the app, which locks the journal and ends
/// the work. Leaving the app still locks it.
final class ForegroundWork {
  ForegroundWork({required void Function(bool on) keepScreenOn})
      : _keepScreenOn = keepScreenOn;

  final void Function(bool on) _keepScreenOn;
  int _running = 0;

  bool get isRunning => _running > 0;

  Future<T> run<T>(Future<T> Function() work) async {
    if (_running++ == 0) _keepScreenOn(true);
    try {
      return await work();
    } finally {
      if (--_running == 0) _keepScreenOn(false);
    }
  }
}

/// `MainActivity.kt`.
void androidKeepScreenOn(bool on) => const MethodChannel('reflect/window')
    .invokeMethod<void>('keepScreenOn', on);
