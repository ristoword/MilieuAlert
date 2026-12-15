import 'package:wakelock_plus/wakelock_plus.dart';

/// Android and iOS: keep the screen on (the web has its own implementation).
Future<bool> acquireScreenWakeLockImpl() async {
  try {
    await WakelockPlus.enable();
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> releaseScreenWakeLockImpl() async {
  try {
    await WakelockPlus.disable();
  } catch (_) {}
}
