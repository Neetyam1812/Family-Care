import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:familycare/core/network/api_client.dart';
import 'package:familycare/core/network/api_endpoints.dart';
import 'package:familycare/features/medicines/data/services/medicine_alarm_service.dart';
import 'package:familycare/features/medicines/presentation/screens/medicine_alarm_screen.dart';
import 'package:familycare/main.dart';
import 'package:familycare/models/medicine_model.dart';
import 'package:familycare/models/appointment_model.dart';
import 'package:familycare/services/auth_service.dart';
import 'package:familycare/services/medicine_service.dart';
import 'package:familycare/services/settings_service.dart';

@pragma('vm:entry-point')
void notificationTapBackground(NotificationResponse response) {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(NotificationService.handleBackgroundAction(response));
}

class NotificationService {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static const String channelMedicineId = 'medicine_reminders';
  static const String channelMedicineName = 'Medicine Reminders';
  static const String channelMedicineDesc =
      'Daily reminders to take scheduled medications';

  static const String channelAppointmentId = 'appointment_reminders';
  static const String channelAppointmentName = 'Appointment Reminders';
  static const String channelAppointmentDesc =
      'Reminders for upcoming doctor appointments';

  static bool _initialized = false;
  static String? pendingLaunchPayload;
  static bool get _isFlutterTest =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  /// Stable FNV-1a 32-bit hash (safe across Dart isolates/restarts).
  static int stableHash32(String input) {
    int hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash & 0x7FFFFFFF;
  }

  static String _groupKey(String forWhom, String time) =>
      '${forWhom.trim().toLowerCase()}|${time.trim().toUpperCase()}';

  static int _medicineBaseSlot(String key) => (stableHash32(key) % 4000) * 20;

  static int _medicineSnoozeId(String key) =>
      (stableHash32(key) % 100000) + 200000;

  static Future<void> cancelNotificationById(int? id) async {
    if (id == null || !_initialized || _isFlutterTest) return;
    try {
      await _plugin.cancel(id);
    } catch (e) {
      debugPrint('NotificationService.cancelNotificationById error: $e');
    }
  }

  static Map<String, dynamic>? _parseMedicinePayload(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim();
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map<String, dynamic>) {
          if (decoded['type'] == 'medicine' ||
              decoded['medicineId'] != null ||
              decoded['medicineIds'] != null) {
            return decoded;
          }
          return null;
        }
      } catch (_) {}
    }
    return {
      'type': 'medicine',
      'medicineId': trimmed,
      'medicineIds': [trimmed],
      'scheduledAt': DateTime.now().toIso8601String(),
      'snoozeCount': 0,
    };
  }

  static String _buildMedicinePayload(
    List<MedicineModel> meds,
    DateTime scheduledAt, {
    required int notificationId,
    int snoozeCount = 0,
    bool isSnooze = false,
  }) {
    final first = meds.first;
    return jsonEncode({
      'type': 'medicine',
      'notificationId': notificationId,
      'medicineId': first.id,
      'medicineIds': meds.map((m) => m.id).toList(),
      'names': meds.map((m) => m.name).toList(),
      'dosages': meds.map((m) => m.dosage).toList(),
      'instructions': meds.map((m) => m.instructions).toList(),
      'forWhom': first.forWhom,
      'time': first.time,
      'scheduledAt': scheduledAt.toIso8601String(),
      'snoozeCount': snoozeCount,
      if (isSnooze) 'snooze': true,
    });
  }

  static List<MedicineModel> _medicinesFromPayload(
    Map<String, dynamic> parsed,
    DateTime scheduledAt,
  ) {
    final ids = (parsed['medicineIds'] is List)
        ? (parsed['medicineIds'] as List).map((e) => e.toString()).toList()
        : <String>[
            if (parsed['medicineId'] != null) parsed['medicineId'].toString(),
          ];
    final names = (parsed['names'] is List)
        ? (parsed['names'] as List).map((e) => e.toString()).toList()
        : const <String>[];
    final dosages = (parsed['dosages'] is List)
        ? (parsed['dosages'] as List).map((e) => e.toString()).toList()
        : const <String>[];
    final instructionsList = (parsed['instructions'] is List)
        ? (parsed['instructions'] as List).map((e) => e.toString()).toList()
        : const <String>[];
    final forWhom = parsed['forWhom']?.toString() ?? 'Family Member';
    final time = parsed['time']?.toString() ?? '08:00 AM';

    final result = <MedicineModel>[];
    for (int i = 0; i < ids.length; i++) {
      final id = ids[i];
      final name = i < names.length ? names[i] : '';
      final dosage = i < dosages.length ? dosages[i] : '1 dose';
      final instr = i < instructionsList.length
          ? instructionsList[i]
          : 'After food';

      final live = MedicineService.currentMedicines.where((m) {
        if (m.id == id) return true;
        if (name.isNotEmpty &&
            m.name.trim().toLowerCase() == name.trim().toLowerCase() &&
            m.time.trim().toUpperCase() == time.trim().toUpperCase() &&
            m.forWhom.trim().toLowerCase() == forWhom.trim().toLowerCase()) {
          return true;
        }
        return false;
      }).toList();

      if (live.isNotEmpty) {
        result.add(live.first);
      } else {
        result.add(
          MedicineModel(
            id: id,
            name: name.isNotEmpty ? name : 'Medication Reminder',
            dosage: dosage,
            time: time,
            slot: MedicineModel.normalizeSlot(null, time: time),
            forWhom: forWhom,
            instructions: instr,
          ),
        );
      }
    }
    return result;
  }

  static Future<void> handleBackgroundAction(NotificationResponse response) async {
    try {
      await init();
      await ApiClient.init();
      await AuthService.restoreSession();
      await MedicineService.init(isBackgroundIsolate: true);
      await handleNotificationResponse(response, fromBackground: true);
    } catch (e) {
      debugPrint('NotificationService: background action error: $e');
    }
  }

  static void handlePendingLaunchPayload() {
    final payload = pendingLaunchPayload;
    pendingLaunchPayload = null;
    if (payload == null || payload.isEmpty) return;
    unawaited(
      handleNotificationResponse(
        NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: payload,
        ),
      ),
    );
  }

  static Future<void> handleNotificationResponse(
    NotificationResponse response, {
    bool fromBackground = false,
  }) async {
    final parsed = _parseMedicinePayload(response.payload);
    if (parsed == null) return;

    final scheduledAt =
        DateTime.tryParse(parsed['scheduledAt']?.toString() ?? '') ??
            DateTime.now();
    final snoozeCount = (parsed['snoozeCount'] as num?)?.toInt() ?? 0;
    final notificationId = (parsed['notificationId'] as num?)?.toInt();
    final meds = _medicinesFromPayload(parsed, scheduledAt);
    if (meds.isEmpty) return;

    final actionId = response.actionId;

    if (actionId == 'complete') {
      await MedicineAlarmService.stopRinging();
      await cancelNotificationById(notificationId);
      for (final m in meds) {
        await cancelSnooze(_groupKey(m.forWhom, m.time));
        await MedicineService.markTaken(
          m.id,
          name: m.name,
          time: m.time,
          forWhom: m.forWhom,
        );
        await MedicineService.logDoseEvent(
          m.id,
          'COMPLETED',
          scheduledAt,
          snoozeCount,
        );
      }
      return;
    }

    if (actionId == 'snooze') {
      await MedicineAlarmService.stopRinging();
      await cancelNotificationById(notificationId);
      if (snoozeCount < 3) {
        final nextSnooze = snoozeCount + 1;
        await snoozeMedicines(
          meds,
          scheduledAt: scheduledAt,
          snoozeCount: nextSnooze,
        );
        for (final m in meds) {
          await MedicineService.logDoseEvent(
            m.id,
            'SNOOZED',
            scheduledAt,
            nextSnooze,
          );
        }
      } else {
        for (final m in meds) {
          await MedicineService.logDoseEvent(
            m.id,
            'MISSED',
            scheduledAt,
            snoozeCount,
          );
        }
      }
      return;
    }

    if (fromBackground) return;
    if (MedicineAlarmScreen.isOpen) return;

    await cancelNotificationById(notificationId);

    final nav = FamilyCareApp.navigatorKey.currentState;
    if (nav == null) {
      pendingLaunchPayload = response.payload;
      return;
    }
    unawaited(
      nav.push(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => MedicineAlarmScreen(
            medicineId: meds.first.id,
            medicinesFromPayload: meds,
            notificationId: notificationId,
            scheduledAt: scheduledAt,
            snoozeCount: snoozeCount,
          ),
        ),
      ),
    );
  }

  /// Initialize timezone database, notification channels, and platform settings
  static Future<void> init() async {
    if (_initialized) return;

    tz.initializeTimeZones();
    if (_isFlutterTest) {
      try {
        tz.setLocalLocation(tz.getLocation('UTC'));
      } catch (_) {}
      _initialized = true;
      return;
    }
    try {
      final String timeZoneName = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(timeZoneName));
    } catch (e) {
      debugPrint('NotificationService.init: failed to get local timezone: $e');
      try {
        tz.setLocalLocation(tz.getLocation('UTC'));
      } catch (e2) {
        debugPrint(
          'NotificationService.init: failed to set fallback UTC timezone: $e2',
        );
      }
    }

    const AndroidInitializationSettings androidInit =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const DarwinInitializationSettings iosInit = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    const InitializationSettings initSettings = InitializationSettings(
      android: androidInit,
      iOS: iosInit,
    );

    try {
      await _plugin.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          debugPrint('Notification clicked with payload: ${response.payload}');
          unawaited(handleNotificationResponse(response));
        },
        onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
      );

      final launchDetails = await _plugin.getNotificationAppLaunchDetails();
      if (launchDetails != null &&
          launchDetails.didNotificationLaunchApp &&
          launchDetails.notificationResponse?.payload != null) {
        pendingLaunchPayload = launchDetails.notificationResponse!.payload;
      }

      // Request permissions and configure high-importance channel with buzzer/vibration
      final androidPlugin = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (androidPlugin != null) {
        final vibrationPattern = Int64List.fromList([0, 800, 400, 800, 400, 1000]);
        final AndroidNotificationChannel medicineChannel =
            AndroidNotificationChannel(
              channelMedicineId,
              channelMedicineName,
              description: channelMedicineDesc,
              importance: Importance.max,
              playSound: true,
              enableVibration: true,
              vibrationPattern: vibrationPattern,
              audioAttributesUsage: AudioAttributesUsage.alarm,
            );
        await androidPlugin.createNotificationChannel(medicineChannel);
        await androidPlugin.requestNotificationsPermission();
        try {
          await androidPlugin.requestExactAlarmsPermission();
        } catch (_) {}
      }

      final iosPlugin = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      if (iosPlugin != null) {
        await iosPlugin.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
      }
    } catch (e) {
      debugPrint('NotificationService: plugin initialization skipped or failed: $e');
    }

    _initialized = true;
  }

  /// Helper to parse time strings like "8:00 AM", "1:00 PM", "18:00"
  static TimeOfDay? parseTimeString(String timeStr) {
    try {
      final clean = timeStr.trim().toUpperCase();
      final isPm = clean.contains('PM');
      final isAm = clean.contains('AM');
      final digitsOnly = clean.replaceAll(RegExp(r'[^\d:]'), '');
      final timeParts = digitsOnly.split(':');
      if (timeParts.isEmpty) return null;
      int hour = int.tryParse(timeParts[0]) ?? 8;
      int minute = timeParts.length > 1 ? (int.tryParse(timeParts[1]) ?? 0) : 0;
      if (isPm && hour < 12) hour += 12;
      if (isAm && hour == 12) hour = 0;
      return TimeOfDay(hour: hour, minute: minute);
    } catch (_) {
      return null;
    }
  }

  static tz.TZDateTime _nextInstanceOfTime(int hour, int minute) {
    final tz.TZDateTime now = tz.TZDateTime.now(tz.local);
    tz.TZDateTime scheduledDate = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    if (scheduledDate.isBefore(now)) {
      scheduledDate = scheduledDate.add(const Duration(days: 1));
    }
    return scheduledDate;
  }

  static NotificationDetails _medicineNotificationDetails() {
    final vibrationPattern = Int64List.fromList([0, 800, 400, 800, 400, 1000]);
    final AndroidNotificationDetails androidDetails =
        AndroidNotificationDetails(
      channelMedicineId,
      channelMedicineName,
      channelDescription: channelMedicineDesc,
      importance: Importance.max,
      priority: Priority.high,
      playSound: true,
      enableVibration: true,
      vibrationPattern: vibrationPattern,
      category: AndroidNotificationCategory.alarm,
      audioAttributesUsage: AudioAttributesUsage.alarm,
      fullScreenIntent: true,
      actions: const <AndroidNotificationAction>[
        AndroidNotificationAction(
          'complete',
          'Complete',
          showsUserInterface: true,
        ),
        AndroidNotificationAction(
          'snooze',
          'Snooze 5 min',
          showsUserInterface: false,
        ),
      ],
    );

    return NotificationDetails(
      android: androidDetails,
      iOS: const DarwinNotificationDetails(
        sound: 'default',
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );
  }

  static Future<void> _zonedScheduleWithFallback({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduledDate,
    required NotificationDetails details,
    required String payload,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    try {
      await _plugin.zonedSchedule(
        id,
        title,
        body,
        scheduledDate,
        details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: matchDateTimeComponents,
        payload: payload,
      );
    } catch (e) {
      debugPrint('NotificationService: exact schedule failed, falling back to inexact: $e');
      try {
        await _plugin.zonedSchedule(
          id,
          title,
          body,
          scheduledDate,
          details,
          androidScheduleMode: AndroidScheduleMode.inexact,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: matchDateTimeComponents,
          payload: payload,
        );
      } catch (e2) {
        debugPrint('Error scheduling medicine notification: $e2');
      }
    }
  }

  /// Schedule reminder(s) for a medicine or grouped medicines (by forWhom + time)
  static Future<void> scheduleMedicine(MedicineModel medicine) async {
    await scheduleMedicineGroup([medicine]);
  }

  static Future<void> scheduleMedicineGroup(List<MedicineModel> rawMeds) async {
    if (!_initialized) await init();
    if (_isFlutterTest || rawMeds.isEmpty) return;

    final activeMeds = rawMeds.where((m) => !m.isCourseCompleted).toList();
    if (!SettingsService.medicineAlarmsEnabled || activeMeds.isEmpty) {
      return;
    }

    final lead = activeMeds.first;
    final parsedTime = parseTimeString(lead.time);
    if (parsedTime == null) return;

    final key = _groupKey(lead.forWhom, lead.time);
    final baseSlot = _medicineBaseSlot(key);
    final platformDetails = _medicineNotificationDetails();
    const title = 'Medication Reminder';
    final namesSummary = activeMeds.map((m) => '${m.name} (${m.dosage})').join(', ');
    final body = 'Time for ${lead.forWhom}: $namesSummary';

    final anyFiniteOrCustom = activeMeds.any((m) {
      final f = m.frequencyType.trim().toUpperCase();
      return m.endDate != null ||
          (m.durationDays != null && m.durationDays! > 0) ||
          f != 'DAILY';
    });

    if (anyFiniteOrCustom) {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      int offsetId = 0;
      for (int i = 0; i < 14 && offsetId < 19; i++) {
        final day = today.add(Duration(days: i));
        final dueMeds = activeMeds.where((m) => m.isDueOn(day)).toList();
        if (dueMeds.isEmpty) continue;
        final scheduledLocal = DateTime(
          day.year,
          day.month,
          day.day,
          parsedTime.hour,
          parsedTime.minute,
        );
        if (!scheduledLocal.isAfter(now)) continue;
        final tzDate = tz.TZDateTime.from(scheduledLocal, tz.local);
        final notifId = baseSlot + offsetId;
        await _zonedScheduleWithFallback(
          id: notifId,
          title: title,
          body: 'Time for ${lead.forWhom}: ${dueMeds.map((m) => '${m.name} (${m.dosage})').join(', ')}',
          scheduledDate: tzDate,
          details: platformDetails,
          payload: _buildMedicinePayload(
            dueMeds,
            scheduledLocal,
            notificationId: notifId,
          ),
        );
        offsetId++;
      }
      return;
    }

    // Ongoing DAILY group
    final scheduledDate = _nextInstanceOfTime(
      parsedTime.hour,
      parsedTime.minute,
    );
    await _zonedScheduleWithFallback(
      id: baseSlot,
      title: title,
      body: body,
      scheduledDate: scheduledDate,
      details: platformDetails,
      matchDateTimeComponents: DateTimeComponents.time,
      payload: _buildMedicinePayload(
        activeMeds,
        scheduledDate,
        notificationId: baseSlot,
      ),
    );
  }

  /// Schedule a one-shot 5-minute snooze alarm for one or more medicines
  static Future<void> snoozeMedicines(
    List<MedicineModel> meds, {
    required DateTime scheduledAt,
    required int snoozeCount,
  }) async {
    if (!_initialized) await init();
    if (_isFlutterTest || meds.isEmpty) return;
    if (!SettingsService.medicineAlarmsEnabled) return;

    final lead = meds.first;
    final snoozeId = _medicineSnoozeId(_groupKey(lead.forWhom, lead.time));
    final snoozeDate = tz.TZDateTime.now(tz.local).add(const Duration(minutes: 5));
    await _zonedScheduleWithFallback(
      id: snoozeId,
      title: 'Medication Reminder (Snoozed)',
      body: 'Time for ${lead.forWhom}: ${meds.map((m) => m.name).join(', ')}',
      scheduledDate: snoozeDate,
      details: _medicineNotificationDetails(),
      payload: _buildMedicinePayload(
        meds,
        scheduledAt,
        notificationId: snoozeId,
        snoozeCount: snoozeCount,
        isSnooze: true,
      ),
    );
  }

  /// Cancel any pending snooze notification for a group key or medicine id
  static Future<void> cancelSnooze(String keyOrId) async {
    if (!_initialized || _isFlutterTest) return;
    try {
      await _plugin.cancel(_medicineSnoozeId(keyOrId));
    } catch (e) {
      debugPrint('NotificationService: cancelSnooze error: $e');
    }
  }

  /// Cancel all scheduled reminders for a medicine or group key
  static Future<void> cancelMedicine(String keyOrId) async {
    if (!_initialized || _isFlutterTest) return;
    final baseSlot = _medicineBaseSlot(keyOrId);
    final legacyId = keyOrId.hashCode.abs() % 100000;
    try {
      await _plugin.cancel(legacyId);
      await _plugin.cancel(_medicineSnoozeId(keyOrId));
      for (int i = 0; i < 20; i++) {
        await _plugin.cancel(baseSlot + i);
      }
    } catch (e) {
      debugPrint('NotificationService: cancelMedicine error: $e');
    }
  }

  /// Reschedule all medicine notifications grouped by (forWhom + time)
  static Future<void> rescheduleAll() async {
    if (!_initialized) await init();
    if (_isFlutterTest) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool('fc_alarms_migrated_fnv1a_v1') ?? false)) {
        await _plugin.cancelAll();
        await prefs.setBool('fc_alarms_migrated_fnv1a_v1', true);
      }
    } catch (e) {
      debugPrint('NotificationService: alarm migration check error: $e');
    }

    for (final med in MedicineService.currentMedicines) {
      await cancelMedicine(med.id);
      await cancelMedicine(_groupKey(med.forWhom, med.time));
    }

    if (!SettingsService.medicineAlarmsEnabled) {
      return;
    }

    final user = AuthService.currentUser;
    Iterable<MedicineModel> targetMeds;
    if (!user.isAdmin) {
      targetMeds = MedicineService.myMedicines;
    } else if (SettingsService.alarmScope == 'MINE' &&
        user.linkedMemberId != null &&
        user.linkedMemberId!.isNotEmpty) {
      targetMeds = MedicineService.currentMedicines.where(
        (m) => m.memberId == user.linkedMemberId,
      );
    } else {
      targetMeds = MedicineService.currentMedicines;
    }

    final groups = <String, List<MedicineModel>>{};
    for (final med in targetMeds) {
      final k = _groupKey(med.forWhom, med.time);
      groups.putIfAbsent(k, () => []).add(med);
    }

    for (final group in groups.values) {
      await scheduleMedicineGroup(group);
    }
  }

  /// Schedule an appointment reminder
  static Future<void> scheduleAppointment(AppointmentModel appointment) async {
    if (!_initialized) await init();
    if (_isFlutterTest) return;

    final scheduled = appointment.scheduledAt;
    if (scheduled == null) return;

    DateTime reminderDate;
    final option = appointment.reminder;
    if (option == '15 minutes before') {
      reminderDate = scheduled.subtract(const Duration(minutes: 15));
    } else if (option == '1 hour before') {
      reminderDate = scheduled.subtract(const Duration(hours: 1));
    } else if (option == '2 hours before') {
      reminderDate = scheduled.subtract(const Duration(hours: 2));
    } else if (option == 'Morning of visit (8:00 AM)') {
      reminderDate = DateTime(
        scheduled.year,
        scheduled.month,
        scheduled.day,
        8,
        0,
      );
    } else {
      // Default: '1 day before'
      reminderDate = scheduled.subtract(const Duration(days: 1));
    }

    if (reminderDate.isBefore(DateTime.now())) {
      // Reminder is already in the past
      return;
    }

    final id = (appointment.id.hashCode.abs() % 100000) + 100000;
    final tzReminder = tz.TZDateTime.from(reminderDate, tz.local);

    const AndroidNotificationDetails androidDetails =
        AndroidNotificationDetails(
          channelAppointmentId,
          channelAppointmentName,
          channelDescription: channelAppointmentDesc,
          importance: Importance.max,
          priority: Priority.high,
        );

    const NotificationDetails platformDetails = NotificationDetails(
      android: androidDetails,
      iOS: DarwinNotificationDetails(sound: 'default'),
    );

    try {
      await _plugin.zonedSchedule(
        id,
        'Doctor Appointment: ${appointment.doctorName}',
        'Appointment for ${appointment.memberTarget} with ${appointment.doctorName} (${appointment.specialty}) at ${appointment.dateTime}',
        tzReminder,
        platformDetails,
        androidScheduleMode: AndroidScheduleMode.inexact,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        payload: appointment.id,
      );
    } catch (e) {
      debugPrint('Error scheduling appointment notification: $e');
    }
  }

  /// Cancel an appointment reminder
  static Future<void> cancelAppointment(String appointmentId) async {
    if (!_initialized || _isFlutterTest) return;
    final id = (appointmentId.hashCode.abs() % 100000) + 100000;
    try {
      await _plugin.cancel(id);
    } catch (e) {
      debugPrint('NotificationService: cancelAppointment error: $e');
    }
  }

  /// Cancel all scheduled notifications across medicines and appointments
  static Future<void> cancelAll() async {
    if (!_initialized || _isFlutterTest) return;
    try {
      await _plugin.cancelAll();
    } catch (e) {
      debugPrint('NotificationService: cancelAll error: $e');
    }
  }

  static final ValueNotifier<List<Map<String, dynamic>>>
      serverNotificationsNotifier =
      ValueNotifier<List<Map<String, dynamic>>>([]);

  static Future<void> fetchServerNotifications() async {
    try {
      final token = await AuthService.getSessionToken();
      if (ApiClient.baseUrl.isEmpty || token == null || token.isEmpty) return;
      final res = await ApiClient.requestDetailed(
        ApiEndpoints.notifications,
        token: token,
      );
      if (res.isSuccess && res.data is Map && res.data['items'] is List) {
        serverNotificationsNotifier.value = (res.data['items'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      }
    } catch (e) {
      debugPrint('NotificationService: fetchServerNotifications error: $e');
    }
  }

  static Future<void> markServerNotificationRead(String id) async {
    try {
      final token = await AuthService.getSessionToken();
      if (ApiClient.baseUrl.isEmpty || token == null || token.isEmpty) return;
      await ApiClient.requestDetailed(
        ApiEndpoints.notificationRead(id),
        method: 'POST',
        token: token,
      );
      await fetchServerNotifications();
    } catch (e) {
      debugPrint('NotificationService: markServerNotificationRead error: $e');
    }
  }
}
