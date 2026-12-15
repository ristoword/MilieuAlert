import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants.dart';
import 'settings_provider.dart';

/// Whether the server lets the app use the Mapbox map.
///
/// [ready] turns true once the server answered or did not answer in time.
/// Until then the app shows the old map, so a broken Mapbox can be switched
/// off for everybody before it is ever drawn.
class RemoteMapboxState {
  const RemoteMapboxState({required this.ready, required this.allowed});

  final bool ready;
  final bool allowed;
}

/// Reads `allowed` from a `/api/config` answer. Anything unexpected keeps
/// [fallback].
bool parseMapboxAllowed(String body, {required bool fallback}) {
  try {
    final data = jsonDecode(body);
    if (data is Map && data['mapbox'] is bool) return data['mapbox'] as bool;
  } catch (_) {}
  return fallback;
}

class RemoteMapboxNotifier extends StateNotifier<RemoteMapboxState> {
  RemoteMapboxNotifier(this._prefs, {http.Client? client, Duration? timeout})
      : _client = client ?? http.Client(),
        _timeout = timeout ?? const Duration(seconds: 3),
        super(
          RemoteMapboxState(
            ready: false,
            allowed: _prefs.getBool(_key) ?? true,
          ),
        ) {
    unawaited(refresh());
  }

  static const _key = 'remote_mapbox_allowed';

  final SharedPreferences _prefs;
  final http.Client _client;
  final Duration _timeout;

  /// Asks the server again. Called at start and when the app comes back.
  Future<void> refresh() async {
    var allowed = state.allowed;
    try {
      final res = await _client
          .get(Uri.parse('${AppConstants.apiBaseUrl}/api/config'))
          .timeout(_timeout);
      if (res.statusCode == 200) {
        allowed = parseMapboxAllowed(res.body, fallback: allowed);
        await _prefs.setBool(_key, allowed);
      }
    } catch (_) {
      // Offline or slow: keep the last answer the server gave.
    }
    if (!mounted) return;
    state = RemoteMapboxState(ready: true, allowed: allowed);
  }
}

final remoteMapboxProvider =
    StateNotifierProvider<RemoteMapboxNotifier, RemoteMapboxState>((ref) {
  return RemoteMapboxNotifier(ref.watch(sharedPrefsProvider));
});
