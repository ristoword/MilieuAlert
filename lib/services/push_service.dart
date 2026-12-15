import 'package:dio/dio.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../core/constants.dart';

/// Firebase token and the calls that leave or delete the phone's last area.
class PushService {
  PushService({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: AppConstants.apiBaseUrl,
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 10),
            ));

  final Dio _dio;
  Future<bool>? _ready;

  /// False on the web and in builds without `google-services.json`.
  Future<bool> available() => _ready ??= _init();

  Future<bool> _init() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      await Firebase.initializeApp();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> askPermission() async {
    final settings = await FirebaseMessaging.instance.requestPermission();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  // The replacement (registration by installation id) would need another
  // server-side send format; the token API still works.
  // ignore: deprecated_member_use
  Future<String?> token() => FirebaseMessaging.instance.getToken();

  Future<void> register({
    required String deviceId,
    required String token,
    required double lat,
    required double lon,
    required String lang,
  }) =>
      _dio.post('/api/push/register', data: {
        'device_id': deviceId,
        'token': token,
        // About a kilometre: the server needs no more than that.
        'lat': double.parse(lat.toStringAsFixed(2)),
        'lon': double.parse(lon.toStringAsFixed(2)),
        'lang': lang,
      });

  Future<void> unregister(String deviceId) =>
      _dio.post('/api/push/unregister', data: {'device_id': deviceId});
}
