import 'dart:async';

import 'package:flutter/services.dart';

import '../utils/app_logger.dart';
import '../utils/platform_info.dart';

/// Keeps the phone's CPU running for a short, limited time.
///
/// The background service holds no wake lock, so the CPU sleeps while the
/// screen is off and an incoming Bluetooth or TCP packet wakes it. Dart timers
/// stand still meanwhile. Work that depends on a timer, such as resending a
/// message without an ACK, asks for the time it needs here. Every hold has a
/// time limit that Android enforces. Does nothing outside Android.
class CpuWakeService {
  CpuWakeService._();

  static final CpuWakeService instance = CpuWakeService._();

  /// Time left after [release] for writes and notifications.
  static const Duration releaseTail = Duration(milliseconds: 1500);

  static const MethodChannel _channel = MethodChannel('meshcore_open/cpu_wake');

  // Stands still in deep sleep, like the limit Android applies to the lock.
  final Stopwatch _clock = Stopwatch()..start();
  final Map<String, Duration> _heldUntil = {};

  /// Keeps the CPU running for at least [atMost] from now. A hold for the same
  /// [reason] that already lasts longer stays as it is.
  void hold(String reason, Duration atMost) {
    if (!PlatformInfo.isAndroid) return;
    final until = _clock.elapsed + atMost;
    final current = _heldUntil[reason];
    if (current != null && current >= until) return;
    _set(reason, atMost, until);
  }

  /// Ends the hold for [reason] after [releaseTail].
  void release(String reason) {
    if (!PlatformInfo.isAndroid) return;
    final current = _heldUntil.remove(reason);
    final until = _clock.elapsed + releaseTail;
    if (current == null || current <= until) return;
    _set(reason, releaseTail, until);
  }

  void _set(String reason, Duration length, Duration until) {
    _heldUntil[reason] = until;
    unawaited(_invoke(reason, length));
  }

  Future<void> _invoke(String reason, Duration length) async {
    try {
      await _channel.invokeMethod<bool>('hold', {
        'reason': reason,
        'millis': length.inMilliseconds,
      });
    } on PlatformException catch (e) {
      appLogger.warn('CPU wake lock "$reason" failed: $e', tag: 'Power');
    } on MissingPluginException {
      // Widget tests and engines without the app's plugins.
    }
  }
}
