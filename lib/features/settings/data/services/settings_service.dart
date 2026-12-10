import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsService {
  static const String _keyMedicineAlarms = 'fc_setting_medicine_alarms';
  static const String _keySoundHaptics = 'fc_setting_sound_haptics';
  static const String _keyAlarmScope = 'fc_setting_alarm_scope';

  static final ValueNotifier<bool> medicineAlarmsNotifier = ValueNotifier<bool>(
    true,
  );
  static final ValueNotifier<bool> soundHapticsNotifier = ValueNotifier<bool>(
    true,
  );
  static final ValueNotifier<String> alarmScopeNotifier = ValueNotifier<String>(
    'FAMILY',
  );

  static bool get medicineAlarmsEnabled => medicineAlarmsNotifier.value;
  static bool get soundHapticsEnabled => soundHapticsNotifier.value;
  static String get alarmScope => alarmScopeNotifier.value;

  static Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      medicineAlarmsNotifier.value = prefs.getBool(_keyMedicineAlarms) ?? true;
      soundHapticsNotifier.value = prefs.getBool(_keySoundHaptics) ?? true;
      final scope = (prefs.getString(_keyAlarmScope) ?? 'FAMILY').toUpperCase();
      alarmScopeNotifier.value = scope == 'MINE' ? 'MINE' : 'FAMILY';
    } catch (e) {
      debugPrint('SettingsService.init: $e');
    }
  }

  static Future<void> setMedicineAlarms(bool enabled) async {
    medicineAlarmsNotifier.value = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyMedicineAlarms, enabled);
    } catch (e) {
      debugPrint('SettingsService.setMedicineAlarms: $e');
    }
  }

  static Future<void> setSoundHaptics(bool enabled) async {
    soundHapticsNotifier.value = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keySoundHaptics, enabled);
    } catch (e) {
      debugPrint('SettingsService.setSoundHaptics: $e');
    }
  }

  static Future<void> setAlarmScope(String scope) async {
    final normalized = scope.trim().toUpperCase() == 'MINE' ? 'MINE' : 'FAMILY';
    alarmScopeNotifier.value = normalized;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyAlarmScope, normalized);
    } catch (e) {
      debugPrint('SettingsService.setAlarmScope: $e');
    }
  }
}
