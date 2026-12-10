import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/widgets.dart';

import 'package:familycare/core/network/api_client.dart';
import 'package:familycare/core/network/api_endpoints.dart';
import 'package:familycare/features/auth/data/services/auth_service.dart';
import 'package:familycare/features/medicines/data/services/medicine_service.dart';
import 'package:familycare/features/notifications/data/services/notification_service.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp();
    final type = message.data['type']?.toString();
    if (type == 'medicines_changed' || type == 'dose_logged') {
      await ApiClient.init();
      await MedicineService.init();
      await MedicineService.fetchMedicines();
      if (type == 'medicines_changed') {
        await NotificationService.init();
        await NotificationService.rescheduleAll();
      }
    }
  } catch (e) {
    debugPrint('FcmService background handler error: $e');
  }
}

class FcmService {
  static bool _initialized = false;
  static String? _currentToken;
  static StreamSubscription<String>? _tokenSub;
  static StreamSubscription<RemoteMessage>? _msgSub;

  static bool get _isFlutterTest =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  static String get _platformName {
    if (kIsWeb) return 'web';
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    return 'other';
  }

  static Future<void> init() async {
    if (_isFlutterTest || _initialized) return;
    if (AuthService.currentUser.id.isEmpty) return;

    try {
      await Firebase.initializeApp();
    } catch (e) {
      debugPrint(
        'FcmService: Firebase config missing or init failed (sync will run on app resume): $e',
      );
      return;
    }

    try {
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission();
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

      _tokenSub?.cancel();
      _tokenSub = messaging.onRegistered.listen((newToken) {
        if (newToken.isNotEmpty) {
          unawaited(_registerToken(newToken));
        }
      });
      await messaging.register();

      _msgSub?.cancel();
      _msgSub = FirebaseMessaging.onMessage.listen((message) {
        unawaited(_handleForegroundData(message.data));
      });

      _initialized = true;
    } catch (e) {
      debugPrint('FcmService.init warning: $e');
    }
  }

  static Future<void> _registerToken(String token) async {
    _currentToken = token;
    try {
      final authToken = await AuthService.getSessionToken();
      if (ApiClient.baseUrl.isEmpty || authToken == null || authToken.isEmpty) {
        return;
      }
      await ApiClient.requestDetailed(
        ApiEndpoints.devices,
        method: 'POST',
        body: {'token': token, 'platform': _platformName},
        token: authToken,
      );
    } catch (e) {
      debugPrint('FcmService._registerToken error: $e');
    }
  }

  static Future<void> _handleForegroundData(Map<String, dynamic> data) async {
    try {
      final type = data['type']?.toString();
      if (type == 'medicines_changed') {
        await MedicineService.fetchMedicines();
        await NotificationService.rescheduleAll();
      } else if (type == 'dose_logged') {
        await MedicineService.fetchMedicines();
      }
    } catch (e) {
      debugPrint('FcmService._handleForegroundData error: $e');
    }
  }

  static Future<void> unregisterOnLogout() async {
    final token = _currentToken;
    _currentToken = null;
    _initialized = false;
    await _tokenSub?.cancel();
    _tokenSub = null;
    await _msgSub?.cancel();
    _msgSub = null;

    if (token == null || token.isEmpty) return;
    try {
      final authToken = await AuthService.getSessionToken();
      if (ApiClient.baseUrl.isEmpty || authToken == null || authToken.isEmpty) {
        return;
      }
      await ApiClient.requestDetailed(
        ApiEndpoints.deviceByToken(token),
        method: 'DELETE',
        token: authToken,
      );
    } catch (e) {
      debugPrint('FcmService.unregisterOnLogout error: $e');
    }
  }
}
