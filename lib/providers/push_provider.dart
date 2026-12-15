import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/push_service.dart';
import 'hazard_provider.dart';
import 'location_provider.dart';
import 'settings_provider.dart';

const kPushEnabledPref = 'push_nearby_reports';

/// Why switching the notifications on did not work.
enum PushProblem { permission, location, server }

class PushState {
  const PushState({
    this.available = false,
    this.enabled = false,
    this.busy = false,
    this.problem,
  });

  final bool available;
  final bool enabled;
  final bool busy;
  final PushProblem? problem;
}

final pushServiceProvider = Provider<PushService>((ref) => PushService());

final pushProvider = StateNotifierProvider<PushNotifier, PushState>((ref) {
  return PushNotifier(ref);
});

/// Opt-in alerts while the app is closed. Only when the user switched them on,
/// the last approximate position is sent as the app goes to the background.
class PushNotifier extends StateNotifier<PushState> {
  PushNotifier(this._ref) : super(const PushState()) {
    unawaited(_load());
  }

  final Ref _ref;

  PushService get _service => _ref.read(pushServiceProvider);
  bool get _wanted =>
      _ref.read(sharedPrefsProvider).getBool(kPushEnabledPref) ?? false;

  Future<void> _load() async {
    final available = await _service.available();
    if (!mounted) return;
    state = PushState(available: available, enabled: available && _wanted);
  }

  Future<void> setEnabled(bool enabled) async {
    if (state.busy) return;
    state = PushState(
      available: state.available,
      enabled: state.enabled,
      busy: true,
    );
    PushProblem? problem;
    var on = enabled;
    if (enabled) {
      problem = await _turnOn();
      on = problem == null;
    }
    await _ref.read(sharedPrefsProvider).setBool(kPushEnabledPref, on);
    if (!enabled) {
      try {
        await _service.unregister(_ref.read(hazardProvider.notifier).deviceId);
      } catch (_) {
        // Offline: the saved area expires by itself within hours.
      }
    }
    if (!mounted) return;
    state = PushState(
      available: state.available,
      enabled: on,
      problem: problem,
    );
  }

  Future<PushProblem?> _turnOn() async {
    try {
      if (!await _service.askPermission()) return PushProblem.permission;
      if (_ref.read(locationProvider).latitude == null) {
        return PushProblem.location;
      }
      await _send();
      return null;
    } catch (_) {
      return PushProblem.server;
    }
  }

  /// Call when the app leaves the screen or a trip ends.
  Future<void> saveLastArea() async {
    if (!_wanted || !await _service.available()) return;
    try {
      await _send();
    } catch (_) {
      // The next time the app is closed it tries again.
    }
  }

  Future<void> _send() async {
    final loc = _ref.read(locationProvider);
    final lat = loc.latitude;
    final lon = loc.longitude;
    if (lat == null || lon == null) return;
    final token = await _service.token();
    if (token == null) throw StateError('no push token');
    await _service.register(
      deviceId: _ref.read(hazardProvider.notifier).deviceId,
      token: token,
      lat: lat,
      lon: lon,
      lang: _ref.read(localeProvider).languageCode,
    );
  }
}
