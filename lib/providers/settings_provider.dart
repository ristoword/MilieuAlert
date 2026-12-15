import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/navigation_models.dart';
import '../core/constants.dart';

final sharedPrefsProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('Must be overridden in main');
});

final localeProvider = StateNotifierProvider<LocaleNotifier, Locale>((ref) {
  final prefs = ref.watch(sharedPrefsProvider);
  return LocaleNotifier(prefs);
});

class LocaleNotifier extends StateNotifier<Locale> {
  final SharedPreferences _prefs;

  LocaleNotifier(this._prefs)
      : super(Locale(_prefs.getString('locale') ?? 'it'));

  Future<void> setLocale(String languageCode) async {
    state = Locale(languageCode);
    await _prefs.setString('locale', languageCode);
  }
}

final alertDistanceProvider =
    StateNotifierProvider<AlertDistanceNotifier, int>((ref) {
  final prefs = ref.watch(sharedPrefsProvider);
  return AlertDistanceNotifier(prefs);
});

class AlertDistanceNotifier extends StateNotifier<int> {
  final SharedPreferences _prefs;

  AlertDistanceNotifier(this._prefs)
      : super(
            _prefs.getInt('alertDistance') ?? AppConstants.defaultAlertDistance);

  Future<void> setDistance(int meters) async {
    state = meters;
    await _prefs.setInt('alertDistance', meters);
  }
}

final onboardingCompleteProvider =
    StateNotifierProvider<OnboardingNotifier, bool>((ref) {
  final prefs = ref.watch(sharedPrefsProvider);
  return OnboardingNotifier(prefs);
});

class OnboardingNotifier extends StateNotifier<bool> {
  final SharedPreferences _prefs;

  OnboardingNotifier(this._prefs)
      : super(_prefs.getBool('onboardingComplete') ?? false);

  Future<void> complete() async {
    state = true;
    await _prefs.setBool('onboardingComplete', true);
  }
}

final travelModeProvider =
    StateNotifierProvider<TravelModeNotifier, TravelMode>((ref) {
  final prefs = ref.watch(sharedPrefsProvider);
  return TravelModeNotifier(prefs);
});

class TravelModeNotifier extends StateNotifier<TravelMode> {
  TravelModeNotifier(this._prefs)
      : super(parseTravelMode(_prefs.getString('travel_mode')));

  final SharedPreferences _prefs;

  Future<void> setMode(TravelMode mode) async {
    if (state == mode) return;
    state = mode;
    await _prefs.setString('travel_mode', mode.name);
  }
}

/// Draw the driving map with Mapbox (3D buildings) instead of the old tile
/// map. Only used when the app was built with a Mapbox token.
final useMapboxProvider =
    StateNotifierProvider<UseMapboxNotifier, bool>((ref) {
  final prefs = ref.watch(sharedPrefsProvider);
  return UseMapboxNotifier(prefs);
});

class UseMapboxNotifier extends StateNotifier<bool> {
  UseMapboxNotifier(this._prefs) : super(_prefs.getBool('use_mapbox') ?? true);

  final SharedPreferences _prefs;

  Future<void> set(bool value) async {
    state = value;
    await _prefs.setBool('use_mapbox', value);
  }
}

/// Colorful cartoon look for the Mapbox map (on by default). Off means the
/// realistic Mapbox Standard map.
final cartoonMapProvider =
    StateNotifierProvider<CartoonMapNotifier, bool>((ref) {
  final prefs = ref.watch(sharedPrefsProvider);
  return CartoonMapNotifier(prefs);
});

class CartoonMapNotifier extends StateNotifier<bool> {
  CartoonMapNotifier(this._prefs) : super(_prefs.getBool('map_cartoon') ?? true);

  final SharedPreferences _prefs;

  Future<void> set(bool value) async {
    state = value;
    await _prefs.setBool('map_cartoon', value);
  }
}
