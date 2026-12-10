import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'package:familycare/core/utils/device_utils.dart';
import 'package:familycare/features/medicines/data/models/medicine_model.dart';
import 'package:familycare/features/medicines/data/services/medicine_alarm_service.dart';
import 'package:familycare/features/medicines/data/services/medicine_service.dart';
import 'package:familycare/features/notifications/data/services/notification_service.dart';

class MedicineAlarmScreen extends StatefulWidget {
  final String medicineId;
  final List<MedicineModel> medicinesFromPayload;
  final int? notificationId;
  final DateTime scheduledAt;
  final int snoozeCount;

  const MedicineAlarmScreen({
    super.key,
    required this.medicineId,
    this.medicinesFromPayload = const [],
    this.notificationId,
    required this.scheduledAt,
    this.snoozeCount = 0,
  });

  static bool isOpen = false;

  @override
  State<MedicineAlarmScreen> createState() => _MedicineAlarmScreenState();
}

class _MedicineAlarmScreenState extends State<MedicineAlarmScreen>
    with SingleTickerProviderStateMixin {
  static const MethodChannel _alarmKeyChannel =
      MethodChannel('familycare/alarm_keys');

  late final AnimationController _pulseController;
  Timer? _clockTimer;
  DateTime _now = DateTime.now();
  bool _actionHandled = false;
  bool _showSuccessOverlay = false;
  late List<MedicineModel> _medicines;
  final Map<String, bool> _checked = {};
  late int _snoozeCount;

  bool get _isAndroid =>
      !kIsWeb &&
      Platform.isAndroid &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  @override
  void initState() {
    super.initState();
    MedicineAlarmScreen.isOpen = true;
    _snoozeCount = widget.snoozeCount;

    unawaited(NotificationService.cancelNotificationById(widget.notificationId));

    _medicines = _resolveMedicines();
    for (final m in _medicines) {
      _checked[m.id] = true;
    }

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();

    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _now = DateTime.now());
      }
    });

    unawaited(
      MedicineAlarmService.startRinging(
        _medicines,
        onAutoSnooze: () {
          if (mounted && !_actionHandled) {
            unawaited(_handleSnooze());
          }
        },
      ),
    );

    if (_isAndroid) {
      _alarmKeyChannel.setMethodCallHandler(_handleNativeKeyCall);
      unawaited(
        _alarmKeyChannel
            .invokeMethod<void>('registerAlarmKeys')
            .catchError((e) => debugPrint('Alarm keys register error: $e')),
      );
    }
  }

  List<MedicineModel> _resolveMedicines() {
    final seed = widget.medicinesFromPayload.isNotEmpty
        ? widget.medicinesFromPayload
        : [
            MedicineModel(
              id: widget.medicineId,
              name: 'Medication Reminder',
              dosage: '1 dose',
              time: DateFormat('hh:mm a').format(widget.scheduledAt),
              slot: 'Morning',
              forWhom: 'Family Member',
              instructions: 'After food',
            ),
          ];

    return seed.map((item) {
      final live = MedicineService.currentMedicines.where((m) {
        if (m.id == item.id) return true;
        if (item.name != 'Medication Reminder' &&
            m.name.trim().toLowerCase() == item.name.trim().toLowerCase() &&
            m.time.trim().toUpperCase() == item.time.trim().toUpperCase() &&
            m.forWhom.trim().toLowerCase() ==
                item.forWhom.trim().toLowerCase()) {
          return true;
        }
        return false;
      }).toList();
      return live.isNotEmpty ? live.first : item;
    }).toList();
  }

  Future<dynamic> _handleNativeKeyCall(MethodCall call) async {
    if (!mounted || _actionHandled) return;
    if (call.method == 'onPowerComplete') {
      await _handleComplete();
    } else if (call.method == 'onVolumeSnooze') {
      if (_snoozeCount < 3) {
        await _handleSnooze();
      }
    }
  }

  Future<void> _handleComplete() async {
    if (_actionHandled) return;
    final selected = _medicines.where((m) => _checked[m.id] == true).toList();
    if (selected.isEmpty) return;

    _actionHandled = true;
    await MedicineAlarmService.stopRinging();
    await NotificationService.cancelNotificationById(widget.notificationId);

    for (final m in selected) {
      await NotificationService.cancelSnooze(
        '${m.forWhom.trim().toLowerCase()}|${m.time.trim().toUpperCase()}',
      );
      await MedicineService.markTaken(
        m.id,
        name: m.name,
        time: m.time,
        forWhom: m.forWhom,
      );
      await MedicineService.logDoseEvent(
        m.id,
        'COMPLETED',
        widget.scheduledAt,
        _snoozeCount,
      );
    }

    DeviceUtils.hapticSuccess();
    if (!mounted) return;
    setState(() => _showSuccessOverlay = true);

    await Future.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    final label = selected.map((m) => m.name).join(', ');
    messenger?.showSnackBar(
      SnackBar(
        content: Text('$label marked as taken'),
        backgroundColor: const Color(0xFF10B981),
      ),
    );
  }

  Future<void> _handleSnooze() async {
    if (_actionHandled) return;
    _actionHandled = true;

    await MedicineAlarmService.stopRinging();
    await NotificationService.cancelNotificationById(widget.notificationId);

    if (_snoozeCount >= 3) {
      for (final m in _medicines) {
        await MedicineService.logDoseEvent(
          m.id,
          'MISSED',
          widget.scheduledAt,
          _snoozeCount,
        );
      }
      if (mounted) Navigator.of(context).pop();
      return;
    }

    final nextSnooze = _snoozeCount + 1;
    await NotificationService.snoozeMedicines(
      _medicines,
      scheduledAt: widget.scheduledAt,
      snoozeCount: nextSnooze,
    );
    for (final m in _medicines) {
      await MedicineService.logDoseEvent(
        m.id,
        'SNOOZED',
        widget.scheduledAt,
        nextSnooze,
      );
    }

    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('Snoozed for 5 minutes'),
      ),
    );
  }

  @override
  void dispose() {
    MedicineAlarmScreen.isOpen = false;
    _clockTimer?.cancel();
    _pulseController.dispose();
    if (_isAndroid) {
      _alarmKeyChannel.setMethodCallHandler(null);
      unawaited(
        _alarmKeyChannel
            .invokeMethod<void>('unregisterAlarmKeys')
            .catchError((e) => debugPrint('Alarm keys unregister error: $e')),
      );
    }
    unawaited(MedicineAlarmService.stopRinging());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lead = _medicines.first;
    final timeFormatted = DateFormat('hh:mm a').format(_now);
    final dateFormatted = DateFormat('EEEE, MMMM d, yyyy').format(_now);
    final showCourseProgress =
        lead.endDate != null &&
        lead.currentDay != null &&
        lead.totalDays != null;
    final canSnooze = _snoozeCount < 3;

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF141212),
        body: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -0.18),
                    radius: 0.9,
                    colors: [
                      const Color(0xFFEF4444).withValues(alpha: 0.12),
                      const Color(0xFF141212),
                    ],
                  ),
                ),
              ),
            ),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight - 32,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          // Top member pill chip
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF6D5DF6).withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(28),
                              border: Border.all(
                                color: const Color(0xFF6D5DF6).withValues(alpha: 0.6),
                                width: 1.5,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.medication_outlined,
                                  color: Color(0xFFA78BFA),
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    lead.forWhom,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFA78BFA),
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: 16),

                          // Pulsing alarm circle + clock + medicine details
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 232,
                                height: 232,
                                child: AnimatedBuilder(
                                  animation: _pulseController,
                                  builder: (context, child) {
                                    final t1 = _pulseController.value;
                                    final t2 = (t1 + 0.5) % 1.0;
                                    return Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        _buildPulseRing(t1),
                                        _buildPulseRing(t2),
                                        child!,
                                      ],
                                    );
                                  },
                                  child: Container(
                                    width: 200,
                                    height: 200,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF1E1C1C),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: const Color(0xFFEF4444),
                                        width: 3,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: const Color(0xFFEF4444)
                                              .withValues(alpha: 0.28),
                                          blurRadius: 32,
                                          spreadRadius: 4,
                                        ),
                                      ],
                                    ),
                                    child: const Center(
                                      child: Icon(
                                        Icons.alarm,
                                        color: Color(0xFFEF4444),
                                        size: 64,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  timeFormatted,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 60,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -1.0,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                dateFormatted,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Color(0xFFA8A29E),
                                  fontSize: 18,
                                ),
                              ),
                              const SizedBox(height: 18),
                              if (_medicines.length == 1) ...[
                                Text(
                                  lead.name,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 30,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Time for your ${lead.dosage}',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Color(0xFFA8A29E),
                                    fontSize: 18,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1E1C1C),
                                    borderRadius: BorderRadius.circular(24),
                                    border: Border.all(
                                      color: const Color(0xFF3A3533),
                                    ),
                                  ),
                                  child: Text(
                                    lead.instructions.isNotEmpty
                                        ? lead.instructions
                                        : 'After food',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Color(0xFFE7E5E4),
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ] else ...[
                                Text(
                                  '${_medicines.length} Medicines Due',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 24,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                for (final m in _medicines)
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF1E1C1C),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: const Color(0xFF3A3533),
                                      ),
                                    ),
                                    child: CheckboxListTile(
                                      value: _checked[m.id] ?? true,
                                      activeColor: const Color(0xFF10B981),
                                      checkColor: Colors.white,
                                      onChanged: (v) {
                                        setState(() {
                                          _checked[m.id] = v ?? true;
                                        });
                                      },
                                      title: Text(
                                        '${m.name} • ${m.dosage}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 15,
                                        ),
                                      ),
                                      subtitle: Text(
                                        m.instructions.isNotEmpty
                                            ? m.instructions
                                            : 'After food',
                                        style: const TextStyle(
                                          color: Color(0xFFA8A29E),
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                              if (showCourseProgress) ...[
                                const SizedBox(height: 8),
                                Text(
                                  'Day ${lead.currentDay} of ${lead.totalDays} • ${lead.daysLeft} days left',
                                  style: const TextStyle(
                                    color: Color(0xFFA8A29E),
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ],
                          ),

                          const SizedBox(height: 24),

                          // Bottom buttons + footer hint
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  if (canSnooze) ...[
                                    Expanded(
                                      child: SizedBox(
                                        height: 58,
                                        child: OutlinedButton.icon(
                                          style: OutlinedButton.styleFrom(
                                            backgroundColor:
                                                const Color(0xFF2A2523),
                                            foregroundColor: Colors.white,
                                            side: const BorderSide(
                                              color: Color(0xFF3A3533),
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(30),
                                            ),
                                          ),
                                          onPressed: _handleSnooze,
                                          icon: const Icon(
                                            Icons.bedtime_outlined,
                                            size: 20,
                                          ),
                                          label: const Text(
                                            'Snooze 5 min',
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                  ],
                                  Expanded(
                                    child: Container(
                                      height: 58,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(30),
                                        boxShadow: [
                                          BoxShadow(
                                            color: const Color(0xFF10B981)
                                                .withValues(alpha: 0.4),
                                            blurRadius: 18,
                                            offset: const Offset(0, 4),
                                          ),
                                        ],
                                      ),
                                      child: ElevatedButton.icon(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor:
                                              const Color(0xFF10B981),
                                          foregroundColor: Colors.white,
                                          elevation: 0,
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(30),
                                          ),
                                        ),
                                        onPressed: _checked.values.any((v) => v)
                                            ? _handleComplete
                                            : null,
                                        icon: const Icon(Icons.check, size: 22),
                                        label: const Text(
                                          'Complete',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              const Text(
                                'Power button: Complete  |  Volume button: Snooze 5 min',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Color(0xFFA8A29E),
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            if (_showSuccessOverlay)
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.72),
                  child: const Center(
                    child: CircleAvatar(
                      radius: 48,
                      backgroundColor: Color(0xFF10B981),
                      child: Icon(
                        Icons.check_rounded,
                        color: Colors.white,
                        size: 56,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPulseRing(double t) {
    final size = 200.0 + (t * 32.0);
    final opacity = (1.0 - t).clamp(0.0, 1.0) * 0.55;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: const Color(0xFFEF4444).withValues(alpha: opacity),
          width: 1.5,
        ),
      ),
    );
  }
}
