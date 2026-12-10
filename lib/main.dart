import 'dart:async' show unawaited;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:familycare/core/network/api_client.dart';
import 'package:familycare/core/network/fcm_service.dart';
import 'package:familycare/theme/app_theme.dart';
import 'package:familycare/screens/splash_screen.dart';
import 'package:familycare/services/theme_service.dart';
import 'package:familycare/services/senior_mode_service.dart';
import 'package:familycare/services/family_chat_service.dart';
import 'package:familycare/services/language_service.dart';
import 'package:familycare/services/shake_detector_service.dart';
import 'package:familycare/services/support_ticket_service.dart';
import 'package:familycare/services/settings_service.dart';
import 'package:familycare/services/notification_service.dart';
import 'package:familycare/services/sync_queue_service.dart';
import 'package:familycare/services/activity_service.dart';
import 'package:familycare/services/family_service.dart';
import 'package:familycare/services/medicine_service.dart';
import 'package:familycare/services/appointment_service.dart';
import 'package:familycare/services/record_service.dart';
import 'package:familycare/services/vitals_service.dart';
import 'package:familycare/services/auth_service.dart';
import 'package:familycare/features/vitals/data/services/bluetooth_band_service.dart';

Future<void> _safeInit(String name, Future<void> Function() fn) async {
  try {
    await fn();
  } catch (e, stack) {
    debugPrint('SafeInit failed for $name: $e\n$stack');
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    // 1. ApiClient must initialize first to load baseUrl & connectivity status
    await _safeInit('ApiClient', () => ApiClient.init());

    // 2. Independent core/UI services run in parallel
    await Future.wait([
      _safeInit('ThemeService', () => ThemeService.init()),
      _safeInit('SeniorModeService', () => SeniorModeService.init()),
      _safeInit('LanguageService', () => LanguageService.init()),
      _safeInit('SettingsService', () => SettingsService.init()),
      _safeInit('NotificationService', () => NotificationService.init()),
      _safeInit('ShakeDetectorService', () => ShakeDetectorService.init()),
    ]);

    // 3. If an active session is saved locally, populate currentUser before data layer init
    try {
      final isLoggedIn = await AuthService.isLoggedIn();
      if (isLoggedIn) {
        final cachedUser = await AuthService.getUserModel();
        if (cachedUser.id.isNotEmpty) {
          AuthService.currentUserNotifier.value = cachedUser;
        }
      }
    } catch (e) {
      debugPrint('main: session restoration check error: $e');
    }

    // 4. Dependent per-user services: only load at startup if user is logged in
    // If not logged in, they remain unloaded until restoreSession() or login() runs
    if (AuthService.currentUser.id.isNotEmpty) {
      await _safeInit('SyncQueueService', () => SyncQueueService.init());

      await Future.wait([
        _safeInit('ActivityService', () => ActivityService.init()),
        _safeInit('FamilyService', () => FamilyService.init()),
        _safeInit('MedicineService', () => MedicineService.init()),
        _safeInit('AppointmentService', () => AppointmentService.init()),
        _safeInit('RecordService', () => RecordService.init()),
        _safeInit('VitalsService', () => VitalsService.init()),
        _safeInit('FamilyChatService', () => FamilyChatService.init()),
        _safeInit('SupportTicketService', () => SupportTicketService.init()),
      ]);

      // 5. Bluetooth band service init (after family and vitals services)
      await _safeInit('BluetoothBandService', () => BluetoothBandService.init());

      // 6. Initial replay of sync queue & FCM registration
      await _safeInit(
        'SyncQueueService.processQueue',
        () => SyncQueueService.processQueue(),
      );
      unawaited(FcmService.init());
    }
  } catch (e, stack) {
    debugPrint('Fatal error during startup initialization: $e\n$stack');
  }

  // Always reach runApp
  runApp(const FamilyCareApp());
}

class FamilyCareApp extends StatefulWidget {
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  const FamilyCareApp({super.key});

  @override
  State<FamilyCareApp> createState() => _FamilyCareAppState();
}

class _FamilyCareAppState extends State<FamilyCareApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (AuthService.currentUser.id.isNotEmpty) {
      SyncQueueService.startPeriodicSync();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SyncQueueService.stopPeriodicSync();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (AuthService.currentUser.id.isNotEmpty) {
        SyncQueueService.processQueue();
        unawaited(
          MedicineService.reloadFromStorage()
              .then((_) => MedicineService.fetchMedicines())
              .then((_) => NotificationService.rescheduleAll()),
        );
      }
      BluetoothBandService.onAppResume();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: LanguageService.languageNotifier,
      builder: (context, lang, child) {
        return ValueListenableBuilder<ThemeMode>(
          valueListenable: ThemeService.themeModeNotifier,
          builder: (context, themeMode, child) {
            return MaterialApp(
              navigatorKey: FamilyCareApp.navigatorKey,
              title: 'FamilyCare Platform',
              debugShowCheckedModeBanner: false,
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: themeMode,
              builder: (ctx, appChild) {
                final isDark = Theme.of(ctx).brightness == Brightness.dark;
                return AnnotatedRegion<SystemUiOverlayStyle>(
                  value: isDark
                      ? AppTheme.darkSystemUiOverlayStyle
                      : AppTheme.lightSystemUiOverlayStyle,
                  child: appChild ?? const SizedBox.shrink(),
                );
              },
              home: const SplashScreen(),
            );
          },
        );
      },
    );
  }
}
