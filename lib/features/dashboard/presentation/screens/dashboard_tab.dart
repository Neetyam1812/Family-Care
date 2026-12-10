import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:familycare/services/medicine_scan_service.dart';
import 'package:familycare/core/constants/app_colors.dart';
import 'package:familycare/core/network/api_client.dart';
import 'package:familycare/core/utils/device_utils.dart';
import 'package:familycare/models/appointment_model.dart';
import 'package:familycare/models/family_member_model.dart';
import 'package:familycare/models/medicine_model.dart';
import 'package:familycare/services/appointment_service.dart';
import 'package:familycare/services/family_service.dart';
import 'package:familycare/services/medicine_service.dart';
import 'package:familycare/widgets/adherence_progress_ring.dart';
import 'package:familycare/widgets/status_chip.dart';
import 'package:familycare/widgets/low_stock_refill_banner.dart';
import 'package:familycare/widgets/senior_ok_checkin_card.dart';
import 'package:familycare/services/senior_mode_service.dart';
import 'package:familycare/models/activity_log_model.dart';
import 'package:familycare/services/activity_service.dart';
import 'package:familycare/models/user_model.dart';
import 'package:familycare/services/auth_service.dart';
import 'package:familycare/services/language_service.dart';
import 'package:familycare/screens/tabs/vitals_tab.dart';
import 'package:familycare/models/vitals_model.dart';
import 'package:familycare/services/vitals_service.dart';
import 'package:familycare/services/sync_queue_service.dart';
import 'package:familycare/core/utils/id_utils.dart';

class DashboardTab extends StatefulWidget {
  final VoidCallback onNavigateToFamily;
  final VoidCallback onNavigateToAppointments;
  final VoidCallback onNavigateToRecords;
  final VoidCallback? onNavigateToVitals;

  const DashboardTab({
    super.key,
    required this.onNavigateToFamily,
    required this.onNavigateToAppointments,
    required this.onNavigateToRecords,
    this.onNavigateToVitals,
  });

  @override
  State<DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends State<DashboardTab> {
  String _selectedMemberFilter = 'All';
  String? _selectedMemberId;
  String _selectedTimeSlot = MedicineService.slotForHour(DateTime.now().hour);
  bool _showLowStockPopUp = true;
  Timer? _lowStockTimer;

  final List<String> _timeSlots = ['Morning', 'Afternoon', 'Evening', 'Night'];

  String _getSlotLabel(String slot) {
    switch (slot) {
      case 'Morning':
        return 'slot_morning'.tr;
      case 'Afternoon':
        return 'slot_afternoon'.tr;
      case 'Evening':
        return 'slot_evening'.tr;
      case 'Night':
        return 'slot_night'.tr;
      default:
        return slot;
    }
  }

  @override
  void initState() {
    super.initState();
    _selectedTimeSlot = MedicineService.slotForHour(DateTime.now().hour);
    // Auto-dismiss transient low stock reminder after 10 seconds
    _lowStockTimer = Timer(const Duration(seconds: 10), () {
      if (mounted) {
        setState(() => _showLowStockPopUp = false);
      }
    });
  }

  @override
  void dispose() {
    _lowStockTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? AppColors.darkCard : AppColors.lightCard;
    final textColor = isDark ? AppColors.textLight : AppColors.textDark;
    final subtextColor = isDark
        ? AppColors.textMutedDark
        : AppColors.textMutedLight;

    return SingleChildScrollView(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 14,
        bottom: 28 + MediaQuery.of(context).padding.bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 0. Senior Morning "I'm OK" Check-In Banner (Reactive)
          ValueListenableBuilder<bool>(
            valueListenable: SeniorModeService.seniorModeNotifier,
            builder: (context, isSenior, _) {
              if (!isSenior) return const SizedBox.shrink();
              final defaultSenior = FamilyService.currentMembers.isNotEmpty
                  ? FamilyService.currentMembers.first.name
                  : (AuthService.currentUser.name.isNotEmpty
                      ? AuthService.currentUser.name
                      : 'Family Member');
              return Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: SeniorOkCheckinCard(
                  seniorName: _selectedMemberFilter == 'All'
                      ? defaultSenior
                      : _selectedMemberFilter,
                ),
              );
            },
          ),

          // Personalized Welcome Greeting Banner
          ValueListenableBuilder<UserModel>(
            valueListenable: AuthService.currentUserNotifier,
            builder: (context, user, _) {
              final now = DateTime.now();
              final dayNames = [
                'Monday',
                'Tuesday',
                'Wednesday',
                'Thursday',
                'Friday',
                'Saturday',
                'Sunday',
              ];
              final monthNames = [
                'Jan',
                'Feb',
                'Mar',
                'Apr',
                'May',
                'Jun',
                'Jul',
                'Aug',
                'Sep',
                'Oct',
                'Nov',
                'Dec',
              ];
              final dateStr =
                  '${dayNames[now.weekday - 1]}, ${monthNames[now.month - 1]} ${now.day}';

              return Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${'welcome_back'.tr}, ${user.name.isNotEmpty ? user.name : 'Family Member'}',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: textColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$dateStr • ${'household_active'.tr}',
                            style: TextStyle(fontSize: 12, color: subtextColor),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.secondaryTeal.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppColors.secondaryTeal.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.shield_rounded,
                            color: AppColors.secondaryTeal,
                            size: 14,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            (user.role.isNotEmpty ? user.role : 'ADMIN')
                                .replaceAll('_', ' '),
                            style: const TextStyle(
                              color: AppColors.secondaryTeal,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),

          // 1. Family Member Quick-Filter (Horizontal Scroll)
          ValueListenableBuilder<List<FamilyMemberModel>>(
            valueListenable: FamilyService.membersNotifier,
            builder: (context, members, _) {
              final displayedMembers = members.isNotEmpty
                  ? members
                  : FamilyService.currentMembers;
              final seen = <String>{};
              final uniqueMembers = displayedMembers
                  .where((m) => seen.add(m.name.trim().toLowerCase()))
                  .toList();

              if (_selectedMemberFilter != 'All' &&
                  !uniqueMembers.any(
                    (m) =>
                        m.name.trim().toLowerCase() ==
                        _selectedMemberFilter.trim().toLowerCase(),
                  )) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) {
                    setState(() {
                      _selectedMemberFilter = 'All';
                      _selectedMemberId = null;
                    });
                  }
                });
              }

              return SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _buildFilterPill(
                      'All',
                      isSelected: _selectedMemberFilter == 'All',
                      icon: Icons.groups_rounded,
                      color: AppColors.primaryBlue,
                      onTap: () {
                        DeviceUtils.hapticLight();
                        setState(() {
                          _selectedMemberFilter = 'All';
                          _selectedMemberId = null;
                        });
                      },
                    ),
                    ...uniqueMembers.map(
                      (m) => _buildFilterPill(
                        m.name,
                        isSelected: _selectedMemberFilter.trim().toLowerCase() ==
                            m.name.trim().toLowerCase(),
                        icon: m.icon,
                        color: m.color,
                        onTap: () {
                          DeviceUtils.hapticLight();
                          setState(() {
                            _selectedMemberFilter = m.name;
                            _selectedMemberId = m.id;
                          });
                        },
                      ),
                    ),
                  ],
                ),
              );
            },
          ),

          const SizedBox(height: 18),

          // 2. Hero Medicine Compliance Tracker Card
          ValueListenableBuilder<List<MedicineModel>>(
            valueListenable: MedicineService.medicinesNotifier,
            builder: (context, meds, _) {
              final memberMeds =
                  (_selectedMemberFilter == 'All' ||
                      _selectedMemberFilter == 'All Family')
                  ? meds
                  : MedicineService.getMedicinesForMember(
                      _selectedMemberFilter,
                      memberId: _selectedMemberId,
                    );
              final total = memberMeds.length;
              final taken = memberMeds.where((m) => m.isTaken).length;
              final rate = total == 0 ? 0.0 : (taken / total).clamp(0.0, 1.0);

              return Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: AppColors.heroCardGradient,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primaryBlue.withValues(alpha: 0.25),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.18),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.verified_rounded,
                                        color: Color(0xFF60A5FA),
                                        size: 14,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        'compliance_tracker'.tr,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          letterSpacing: 0.8,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _selectedMemberFilter == 'All' ||
                                        _selectedMemberFilter == 'All Family'
                                    ? 'family_wellness'.tr
                                    : '$_selectedMemberFilter\'s Wellness',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '$taken of $total ${'doses_taken'.tr}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                        AdherenceProgressRing(
                          percentage: rate,
                          takenDoses: taken,
                          totalDoses: total,
                          size: 80,
                        ),
                      ],
                    ),

                    const SizedBox(height: 18),
                    const Divider(color: Colors.white24, height: 1),
                    const SizedBox(height: 14),

                    // Time Segment Selector (Morning, Afternoon, Evening, Night)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: _timeSlots.map((slot) {
                        final isSelected = _selectedTimeSlot == slot;
                        final slotMeds = MedicineService.getMedicinesBySlot(
                          slot,
                          memberFilter: _selectedMemberFilter,
                          memberId: _selectedMemberId,
                        );
                        final totalCount = slotMeds.length;
                        final takenCount =
                            slotMeds.where((m) => m.isTaken).length;

                        return Expanded(
                          child: GestureDetector(
                            onTap: () {
                              DeviceUtils.hapticLight();
                              setState(() => _selectedTimeSlot = slot);
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              padding: const EdgeInsets.symmetric(
                                vertical: 8,
                                horizontal: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      _getSlotLabel(slot),
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: isSelected
                                            ? AppColors.primaryBlue
                                            : Colors.white,
                                      ),
                                      maxLines: 1,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      totalCount > 0
                                          ? '$takenCount/$totalCount doses'
                                          : '0 doses',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: isSelected
                                            ? AppColors.primaryBlue
                                            : Colors.white70,
                                      ),
                                      maxLines: 1,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              );
            },
          ),

          const SizedBox(height: 16),

          // 2.5 Low Supply Pill Refill Alert Card (Transient Pop-up with Auto-dismiss)
          if (_showLowStockPopUp)
            ValueListenableBuilder<List<MedicineModel>>(
              valueListenable: MedicineService.medicinesNotifier,
              builder: (context, meds, _) {
                final lowStock = MedicineService.getLowStockForMember(
                  _selectedMemberFilter,
                  memberId: _selectedMemberId,
                );
                if (lowStock.isEmpty) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: LowStockRefillBanner(
                    medicine: lowStock.first,
                    onDismiss: () {
                      DeviceUtils.hapticLight();
                      setState(() => _showLowStockPopUp = false);
                    },
                  ),
                );
              },
            ),

          // 2.6 Vitals & Telemetry Overview Card
          _buildVitalsOverviewCard(cardColor, textColor, subtextColor, isDark),

          // 3. Time-Segmented Medication Checklist
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  '${_getSlotLabel(_selectedTimeSlot)} ${'prescriptions_title'.tr}',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: StatusChip(
                  label: 'Filter: $_selectedMemberFilter',
                  color: AppColors.secondaryTeal,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          ValueListenableBuilder<List<MedicineModel>>(
            valueListenable: MedicineService.medicinesNotifier,
            builder: (context, _, _) {
              final slotMeds = MedicineService.getMedicinesBySlot(
                _selectedTimeSlot,
                memberFilter: _selectedMemberFilter,
                memberId: _selectedMemberId,
              );

              if (slotMeds.isEmpty) {
                final isAll = _selectedMemberFilter == 'All' ||
                    _selectedMemberFilter == 'All Family';
                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: cardColor,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isDark ? Colors.white10 : AppColors.lightBorder,
                    ),
                  ),
                  child: Center(
                    child: Text(
                      isAll
                          ? 'No $_selectedTimeSlot medications scheduled.'
                          : 'No $_selectedTimeSlot medications scheduled for $_selectedMemberFilter.',
                      style: TextStyle(fontSize: 13, color: subtextColor),
                    ),
                  ),
                );
              }

              return Column(
                children: slotMeds.map((med) {
                  return GestureDetector(
                    onLongPress: (AuthService.currentUser.id.isEmpty ||
                            AuthService.currentUser.isAdmin)
                        ? () {
                            DeviceUtils.hapticMedium();
                            _showDeleteMedicineDialog(context, med);
                          }
                        : null,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: cardColor,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: med.isTaken
                              ? AppColors.secondaryTeal.withValues(alpha: 0.35)
                              : (isDark
                                    ? AppColors.darkBorder
                                    : AppColors.lightBorder),
                          width: 1.0,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: isDark ? 0.2 : 0.03,
                            ),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            icon: Icon(
                              med.isTaken
                                  ? Icons.check_circle_rounded
                                  : Icons.radio_button_unchecked_rounded,
                              color: med.isTaken
                                  ? AppColors.secondaryTeal
                                  : subtextColor,
                              size: 28,
                            ),
                            onPressed: () =>
                                MedicineService.toggleMedicine(med.id),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 10,
                                      height: 10,
                                      margin: const EdgeInsets.only(right: 6),
                                      decoration: BoxDecoration(
                                        color: Color(med.colorValue),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        med.name,
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 17,
                                          color: textColor,
                                          decoration: med.isTaken
                                              ? TextDecoration.lineThrough
                                              : null,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    if (_selectedMemberFilter == 'All' ||
                                        _selectedMemberFilter == 'All Family')
                                      StatusChip(
                                        label: med.forWhom,
                                        color: Color(med.colorValue),
                                        fontSize: 12,
                                      ),
                                    StatusChip(
                                      label: med.dosage,
                                      color: AppColors.primaryBlue,
                                      fontSize: 12,
                                    ),
                                    if (med.isLowStock)
                                      StatusChip(
                                        label:
                                            '${med.remainingStock} ${'left_stock'.tr}',
                                        color: const Color(0xFFEF4444),
                                        fontSize: 12,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'For: ${med.forWhom} • ${med.time}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: subtextColor,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  med.instructions,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: AppColors.secondaryTeal,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  med.totalDays != null
                                      ? '${med.scheduleLabel} • Day ${med.currentDay} of ${med.totalDays} • ${med.daysLeft} days left'
                                      : med.scheduleLabel,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: subtextColor,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (med.totalDays != null && !med.isCourseCompleted) ...[
                                  const SizedBox(height: 4),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(2),
                                    child: LinearProgressIndicator(
                                      value: (med.currentDay ?? 1) / (med.totalDays ?? 1),
                                      minHeight: 3,
                                      backgroundColor: AppColors.secondaryTeal.withValues(alpha: 0.15),
                                      valueColor: const AlwaysStoppedAnimation<Color>(
                                        AppColors.secondaryTeal,
                                      ),
                                    ),
                                  ),
                                ] else if (med.isCourseCompleted) ...[
                                  const SizedBox(height: 4),
                                  StatusChip(
                                    label: 'course_completed'.tr,
                                    color: AppColors.success,
                                    fontSize: 11,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),

          const SizedBox(height: 22),

          // 4. Upcoming Doctor Appointment Widget
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'upcoming_consultation'.tr,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: widget.onNavigateToAppointments,
                child: Text(
                  'view_all'.tr,
                  style: const TextStyle(
                    color: AppColors.secondaryTeal,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          ValueListenableBuilder<List<AppointmentModel>>(
            valueListenable: AppointmentService.appointmentsNotifier,
            builder: (context, apts, _) {
              final upcoming = AppointmentService.getByStatus(
                'UPCOMING',
                memberTarget: _selectedMemberFilter,
              );
              if (upcoming.isEmpty) {
                final isAll = _selectedMemberFilter == 'All' ||
                    _selectedMemberFilter == 'All Family';
                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: cardColor,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isDark ? Colors.white10 : AppColors.lightBorder,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.primaryBlue.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.calendar_month_outlined,
                          size: 20,
                          color: AppColors.primaryBlue,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          isAll
                              ? 'No upcoming consultations scheduled.'
                              : 'No upcoming consultations scheduled for $_selectedMemberFilter.',
                          style: TextStyle(fontSize: 12, color: subtextColor),
                        ),
                      ),
                      TextButton(
                        onPressed: widget.onNavigateToAppointments,
                        child: const Text(
                          'Schedule',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.primaryBlue,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }
              final next = upcoming.first;

              return Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: isDark
                        ? AppColors.darkBorder
                        : AppColors.lightBorder,
                    width: 1.0,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.2 : 0.03,
                      ),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: AppColors.primaryBlue.withValues(
                              alpha: 0.15,
                            ),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(
                            Icons.video_call_rounded,
                            color: AppColors.primaryBlue,
                            size: 28,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                next.doctorName,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                  color: textColor,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${next.specialty} • ${next.dateTime}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.secondaryTeal,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                'Patient: ${next.memberTarget} • ${next.clinicAddress}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: subtextColor,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.primaryBlue,
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: next.phone.trim().isNotEmpty
                                ? () =>
                                    DeviceUtils.makePhoneCall(context, next.phone)
                                : null,
                            icon: const Icon(Icons.phone_rounded, size: 16),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'call_clinic'.tr,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.secondaryTeal,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: () {
                              DeviceUtils.hapticLight();
                              DeviceUtils.openMap(context, next.clinicAddress);
                            },
                            icon: const Icon(
                              Icons.directions_rounded,
                              size: 16,
                            ),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'get_directions'.tr,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),

          const SizedBox(height: 22),

          // 5. Quick Actions & Shortcuts
          Text(
            'quick_actions'.tr,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: textColor,
            ),
          ),
          const SizedBox(height: 10),

          Row(
            children: [
              if (AuthService.currentUser.id.isEmpty ||
                  AuthService.currentUser.isAdmin) ...[
                Expanded(
                  child: _buildActionShortcut(
                    icon: Icons.medication_liquid_rounded,
                    label: 'add_pill'.tr,
                    color: AppColors.secondaryTeal,
                    cardColor: cardColor,
                    textColor: textColor,
                    onTap: _showAddMedicineDialog,
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: _buildActionShortcut(
                  icon: Icons.calendar_month_rounded,
                  label: 'book_doctor'.tr,
                  color: AppColors.primaryBlue,
                  cardColor: cardColor,
                  textColor: textColor,
                  onTap: widget.onNavigateToAppointments,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _buildActionShortcut(
                  icon: Icons.upload_file_rounded,
                  label: 'upload_report'.tr,
                  color: const Color(0xFFF59E0B),
                  cardColor: cardColor,
                  textColor: textColor,
                  onTap: widget.onNavigateToRecords,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildActionShortcut(
                  icon: Icons.monitor_heart_rounded,
                  label: 'vitals'.tr,
                  color: const Color(0xFFEF4444),
                  cardColor: cardColor,
                  textColor: textColor,
                  onTap: () {
                    if (widget.onNavigateToVitals != null) {
                      widget.onNavigateToVitals!();
                    } else {
                      final memberFilter =
                          (_selectedMemberFilter == 'All' ||
                              _selectedMemberFilter == 'All Family')
                          ? null
                          : _selectedMemberFilter;
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => Scaffold(
                            appBar: AppBar(title: Text('vitals'.tr)),
                            body: VitalsTab(initialMemberFilter: memberFilter),
                          ),
                        ),
                      );
                    }
                  },
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),

          // 6. Recent Household Health Activity Timeline
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'recent_activity'.tr,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder<bool>(
                valueListenable: ApiClient.isLiveNotifier,
                builder: (context, isLive, _) => StatusChip(
                  label: isLive ? 'Real-Time Sync' : 'device_active'.tr,
                  color: isLive
                      ? AppColors.secondaryTeal
                      : AppColors.primaryBlue,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          ValueListenableBuilder<List<ActivityLogModel>>(
            valueListenable: ActivityService.activityNotifier,
            builder: (context, activities, _) {
              final isAll = _selectedMemberFilter == 'All' ||
                  _selectedMemberFilter == 'All Family';
              final recent = ActivityService.getRecent(
                limit: 5,
                memberFilter: _selectedMemberFilter,
              );
              if (recent.isEmpty) {
                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: cardColor,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isDark ? Colors.white10 : AppColors.lightBorder,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.secondaryTeal.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.history_toggle_off_rounded,
                          size: 20,
                          color: AppColors.secondaryTeal,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          isAll
                              ? 'No recent family activity logged today.'
                              : 'No recent activity logged for $_selectedMemberFilter.',
                          style: TextStyle(fontSize: 12, color: subtextColor),
                        ),
                      ),
                    ],
                  ),
                );
              }

              return Column(
                children: recent.map((act) {
                  IconData actIcon = Icons.notifications_rounded;
                  Color actColor = AppColors.primaryBlue;
                  if (act.type == 'MEDICINE') {
                    actIcon = Icons.medication_rounded;
                    actColor = AppColors.secondaryTeal;
                  } else if (act.type == 'VITALS') {
                    actIcon = Icons.monitor_heart_rounded;
                    actColor = const Color(0xFFEF4444);
                  } else if (act.type == 'CHECKIN') {
                    actIcon = Icons.sentiment_satisfied_alt_rounded;
                    actColor = const Color(0xFF10B981);
                  } else if (act.type == 'APPOINTMENT') {
                    actIcon = Icons.calendar_month_rounded;
                    actColor = const Color(0xFF3B82F6);
                  } else if (act.type == 'EMERGENCY') {
                    actIcon = Icons.warning_amber_rounded;
                    actColor = const Color(0xFFEF4444);
                  }

                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: cardColor,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isDark
                            ? AppColors.darkBorder
                            : AppColors.lightBorder,
                        width: 1.0,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: isDark ? 0.15 : 0.02,
                          ),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: actColor.withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(actIcon, color: actColor, size: 18),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      act.title,
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: textColor,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      act.targetMember,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: AppColors.secondaryTeal,
                                        fontWeight: FontWeight.bold,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                      maxLines: 1,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                act.description,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: subtextColor,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'By ${act.actorName}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: subtextColor.withValues(alpha: 0.8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  Widget _buildFilterPill(
    String label, {
    required bool isSelected,
    required IconData icon,
    required Color color,
    VoidCallback? onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onTap: onTap ??
          () {
            DeviceUtils.hapticLight();
            setState(() {
              _selectedMemberFilter = label;
              _selectedMemberId = null;
            });
          },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? color
              : (isDark ? AppColors.darkCard : AppColors.lightCard),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: isSelected
                ? color
                : (isDark ? AppColors.darkBorder : AppColors.lightBorder),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: isSelected
                  ? color.withValues(alpha: 0.3)
                  : Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
              blurRadius: isSelected ? 8 : 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: isSelected ? Colors.white : color),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: isSelected
                    ? Colors.white
                    : (isDark ? Colors.white : AppColors.textDark),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionShortcut({
    required IconData icon,
    required String label,
    required Color color,
    required Color cardColor,
    required Color textColor,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onTap: () {
        DeviceUtils.hapticLight();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: textColor,
                ),
                textAlign: TextAlign.center,
                maxLines: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVitalsOverviewCard(
    Color cardColor,
    Color textColor,
    Color subtextColor,
    bool isDark,
  ) {
    return ValueListenableBuilder<List<VitalsModel>>(
      valueListenable: VitalsService.vitalsNotifier,
      builder: (context, _, _) {
        final latest = VitalsService.getLatestForMember(_selectedMemberFilter);

        Color statusColor = AppColors.success;
        if (latest?.status == 'CRITICAL') statusColor = AppColors.danger;
        if (latest?.status == 'PRE_RISK') statusColor = AppColors.warning;

        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: AppColors.primaryBlue.withValues(
                              alpha: 0.12,
                            ),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.monitor_heart_rounded,
                            color: AppColors.primaryBlue,
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'vitals'.tr,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: textColor,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (latest != null)
                    StatusChip(
                      label: latest.status,
                      color: statusColor,
                      fontSize: 12,
                    )
                  else
                    const StatusChip(
                      label: 'NO LOGS',
                      color: AppColors.primaryBlue,
                      fontSize: 12,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (latest != null) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Patient: ${latest.memberName}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.secondaryTeal,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      '${latest.timestamp.month}/${latest.timestamp.day} ${latest.timestamp.hour}:${latest.timestamp.minute.toString().padLeft(2, '0')}',
                      style: TextStyle(fontSize: 12, color: subtextColor),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _buildVitalMiniTile(
                        label: 'Blood Pressure',
                        value: latest.bpString,
                        color: AppColors.primaryBlue,
                        textColor: textColor,
                        subtextColor: subtextColor,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildVitalMiniTile(
                        label: 'Glucose',
                        value: latest.glucoseString,
                        color: AppColors.secondaryTeal,
                        textColor: textColor,
                        subtextColor: subtextColor,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _buildVitalMiniTile(
                        label: 'Heart Rate',
                        value: latest.hrString,
                        color: AppColors.danger,
                        textColor: textColor,
                        subtextColor: subtextColor,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildVitalMiniTile(
                        label: 'Oxygen SpO2',
                        value: latest.spo2String,
                        color: AppColors.success,
                        textColor: textColor,
                        subtextColor: subtextColor,
                      ),
                    ),
                  ],
                ),
              ] else ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'No health metrics recorded for $_selectedMemberFilter yet.',
                    style: TextStyle(fontSize: 12, color: subtextColor),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primaryBlue,
                        side: const BorderSide(
                          color: AppColors.primaryBlue,
                          width: 1.2,
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: _showLogVitalDialog,
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text(
                        'Log Metric',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.secondaryTeal,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () {
                        if (widget.onNavigateToVitals != null) {
                          widget.onNavigateToVitals!();
                        } else {
                          final memberFilter =
                              (_selectedMemberFilter == 'All' ||
                                  _selectedMemberFilter == 'All Family')
                              ? null
                              : _selectedMemberFilter;
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => Scaffold(
                                appBar: AppBar(title: Text('vitals'.tr)),
                                body: VitalsTab(
                                  initialMemberFilter: memberFilter,
                                ),
                              ),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.analytics_rounded, size: 16),
                      label: const Text(
                        'View Trends',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildVitalMiniTile({
    required String label,
    required String value,
    required Color color,
    required Color textColor,
    required Color subtextColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 12, color: subtextColor),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showLogVitalDialog() {
    final targetMember = (_selectedMemberFilter == 'All' ||
            _selectedMemberFilter == 'All Family')
        ? (FamilyService.currentMembers.isNotEmpty
            ? FamilyService.currentMembers.first.name
            : 'Family Member')
        : _selectedMemberFilter;

    showDialog(
      context: context,
      builder: (ctx) => _LogVitalDialog(targetMember: targetMember),
    );
  }

  Future<void> _showAddMedicineDialog() async {
    final addedSlot = await showDialog<String>(
      context: context,
      builder: (ctx) => _AddMedicineDialog(
        selectedMemberFilter: _selectedMemberFilter,
      ),
    );
    if (addedSlot != null && mounted && _timeSlots.contains(addedSlot)) {
      setState(() => _selectedTimeSlot = addedSlot);
    }
  }

  void _showDeleteMedicineDialog(BuildContext context, MedicineModel med) {
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            const Icon(Icons.delete_outline_rounded, color: AppColors.danger),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Remove ${med.name}?',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: Text(
          'Are you sure you want to remove ${med.name} (${med.dosage}) for ${med.forWhom} from the medication schedule?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: Text('cancel'.tr),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(dialogCtx);
              await MedicineService.removeMedicine(med.id);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('${med.name} removed from schedule'),
                    backgroundColor: AppColors.danger,
                  ),
                );
              }
            },
            child: const Text('Remove'),
          ),
        ],
      ),
    );
  }
}

class _LogVitalDialog extends StatefulWidget {
  final String targetMember;

  const _LogVitalDialog({required this.targetMember});

  @override
  State<_LogVitalDialog> createState() => _LogVitalDialogState();
}

class _LogVitalDialogState extends State<_LogVitalDialog> {
  late final TextEditingController _sysCtrl;
  late final TextEditingController _diaCtrl;
  late final TextEditingController _glucCtrl;
  late final TextEditingController _hrCtrl;
  late final TextEditingController _spo2Ctrl;
  late final TextEditingController _weightCtrl;
  late final TextEditingController _notesCtrl;
  String _contextType = 'Fasting';

  @override
  void initState() {
    super.initState();
    _sysCtrl = TextEditingController(text: '120');
    _diaCtrl = TextEditingController(text: '80');
    _glucCtrl = TextEditingController(text: '95');
    _hrCtrl = TextEditingController(text: '72');
    _spo2Ctrl = TextEditingController(text: '98');
    _weightCtrl = TextEditingController(text: '65.0');
    _notesCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _sysCtrl.dispose();
    _diaCtrl.dispose();
    _glucCtrl.dispose();
    _hrCtrl.dispose();
    _spo2Ctrl.dispose();
    _weightCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
      ),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppColors.primaryBlue.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.monitor_heart_rounded,
              color: AppColors.primaryBlue,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Log Health Metrics',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Patient: ${widget.targetMember}',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: AppColors.secondaryTeal,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _sysCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Systolic BP',
                      suffixText: 'mmHg',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _diaCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Diastolic BP',
                      suffixText: 'mmHg',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _glucCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Glucose',
                      suffixText: 'mg/dL',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: (_contextType == 'Post-meal')
                        ? 'Post-meal'
                        : 'Fasting',
                    items: const [
                      DropdownMenuItem(
                        value: 'Fasting',
                        child: Text(
                          'Fasting',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'Post-meal',
                        child: Text(
                          'Post-meal',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                    onChanged: (val) => setState(
                      () => _contextType = val ?? 'Fasting',
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Context',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _hrCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Heart Rate',
                      suffixText: 'bpm',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _spo2Ctrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Oxygen SpO2',
                      suffixText: '%',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _weightCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Weight',
                suffixText: 'kg',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _notesCtrl,
              decoration: const InputDecoration(
                labelText: 'Clinical Notes',
                hintText: 'e.g. Rested after walk',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primaryBlue,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            final nav = Navigator.of(context);
            await VitalsService.logVital(
              memberName: widget.targetMember,
              bloodPressureSys: int.tryParse(_sysCtrl.text) ?? 120,
              bloodPressureDia: int.tryParse(_diaCtrl.text) ?? 80,
              bloodGlucose: int.tryParse(_glucCtrl.text) ?? 95,
              glucoseContext: _contextType,
              heartRate: int.tryParse(_hrCtrl.text) ?? 72,
              spo2: int.tryParse(_spo2Ctrl.text) ?? 98,
              weight: double.tryParse(_weightCtrl.text) ?? 65.0,
              notes: _notesCtrl.text,
            );
            if (mounted) {
              nav.pop();
              messenger.showSnackBar(
                const SnackBar(
                  backgroundColor: AppColors.success,
                  content: Text('Health metrics logged and analyzed!'),
                ),
              );
            }
          },
          child: const Text('Save Metric'),
        ),
      ],
    );
  }
}

class _AddMedicineDialog extends StatefulWidget {
  final String selectedMemberFilter;

  const _AddMedicineDialog({required this.selectedMemberFilter});

  @override
  State<_AddMedicineDialog> createState() => _AddMedicineDialogState();
}

class _AddMedicineDialogState extends State<_AddMedicineDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _dosageCtrl;
  late final TextEditingController _stockCtrl;
  late final TextEditingController _instructionsCtrl;
  late final TextEditingController _customIntervalCtrl;
  late final TextEditingController _durationDaysCtrl;
  final ImagePicker _picker = ImagePicker();
  static const List<({String slot, String time, String label})> _timeSlotOptions = [
    (slot: 'Morning', time: '8:00 AM', label: 'Morning (08:00 AM)'),
    (slot: 'Afternoon', time: '1:00 PM', label: 'Afternoon (01:00 PM)'),
    (slot: 'Evening', time: '6:00 PM', label: 'Evening (06:00 PM)'),
    (slot: 'Night', time: '9:00 PM', label: 'Night (09:00 PM)'),
    (slot: 'Night', time: '10:30 PM', label: 'Before Bed (10:30 PM)'),
  ];
  static const List<String> _mealTimingOptions = [
    'Before Breakfast',
    'After Breakfast',
    'Before Lunch',
    'After Lunch',
    'Before Dinner',
    'After Dinner',
    'With Food',
    'Empty Stomach',
  ];
  static const List<({String value, String label})> _frequencyOptions = [
    (value: 'DAILY', label: 'Daily'),
    (value: 'WEEKLY', label: 'Weekly'),
    (value: 'MONTHLY', label: 'Monthly'),
    (value: 'CUSTOM', label: 'Custom (Every N days)'),
  ];
  static const List<String> _weekDayLabels = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  late String _selectedSlotLabel;
  late TimeOfDay _selectedTime;
  String _selectedMealTiming = 'After Lunch';
  String _frequencyType = 'DAILY';
  final Set<int> _selectedWeekDays = {DateTime.now().weekday};
  int _selectedMonthDay = DateTime.now().day;
  bool _isOngoing = true;
  late final List<String> _availableMembers;
  late String _selectedMember;
  bool _isSaving = false;
  bool _isScanning = false;

  String _formatTimeOfDay(TimeOfDay t) {
    final hour = t.hourOfPeriod == 0 ? 12 : t.hourOfPeriod;
    final min = t.minute.toString().padLeft(2, '0');
    final period = t.period == DayPeriod.am ? 'AM' : 'PM';
    return '$hour:$min $period';
  }

  TimeOfDay _defaultTimeForSlotLabel(String label) {
    final lower = label.toLowerCase();
    if (lower.contains('afternoon')) return const TimeOfDay(hour: 13, minute: 0);
    if (lower.contains('evening')) return const TimeOfDay(hour: 18, minute: 0);
    if (lower.contains('before bed')) return const TimeOfDay(hour: 22, minute: 30);
    if (lower.contains('night')) return const TimeOfDay(hour: 21, minute: 0);
    return const TimeOfDay(hour: 8, minute: 0);
  }

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController();
    _dosageCtrl = TextEditingController();
    _stockCtrl = TextEditingController(text: '30');
    _instructionsCtrl = TextEditingController(text: 'Take with water');
    _customIntervalCtrl = TextEditingController(text: '2');
    _durationDaysCtrl = TextEditingController(text: '7');
    _selectedSlotLabel = _timeSlotOptions.first.label;
    _selectedTime = _defaultTimeForSlotLabel(_selectedSlotLabel);

    _availableMembers = FamilyService.uniqueMemberNames();
    if (_availableMembers.isEmpty) {
      final currentUserName = AuthService.currentUser.name.trim();
      _availableMembers.add(
        currentUserName.isNotEmpty ? currentUserName : 'Family Member',
      );
    }

    _selectedMember = _availableMembers.first;
    if (widget.selectedMemberFilter != 'All' &&
        widget.selectedMemberFilter != 'All Family' &&
        _availableMembers.any(
          (m) =>
              m.toLowerCase() == widget.selectedMemberFilter.trim().toLowerCase(),
        )) {
      _selectedMember = _availableMembers.firstWhere(
        (m) =>
            m.toLowerCase() == widget.selectedMemberFilter.trim().toLowerCase(),
      );
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _dosageCtrl.dispose();
    _stockCtrl.dispose();
    _instructionsCtrl.dispose();
    _customIntervalCtrl.dispose();
    _durationDaysCtrl.dispose();
    super.dispose();
  }

  Future<void> _scanMedicinePhoto(ImageSource source) async {
    if (_isScanning || _isSaving) return;
    try {
      DeviceUtils.hapticLight();
      final XFile? pickedFile = await _picker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1280,
        maxHeight: 1280,
      );
      if (pickedFile == null || !mounted) return;

      setState(() => _isScanning = true);
      final result = await MedicineScanService.scanImage(File(pickedFile.path));
      if (!mounted) return;

      if (result.isEmpty ||
          (result.medicineName.isEmpty && result.strength.isEmpty)) {
        setState(() => _isScanning = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not read medicine details. Try a clearer photo or type manually.',
            ),
          ),
        );
        return;
      }

      DeviceUtils.hapticSuccess();
      setState(() {
        _isScanning = false;
        if (result.medicineName.isNotEmpty) {
          _nameCtrl.text = result.medicineName;
        }
        final dosageText = result.strength.isNotEmpty
            ? (result.form != null
                  ? '${result.strength} ${result.form}'
                  : result.strength)
            : (result.form ?? '');
        if (dosageText.isNotEmpty) {
          _dosageCtrl.text = dosageText;
        }
        if (result.instructions != null && result.instructions!.isNotEmpty) {
          final lowerInst = result.instructions!.toLowerCase();
          if (lowerInst.contains('before food')) {
            _selectedMealTiming = 'Before Lunch';
          } else if (lowerInst.contains('after food')) {
            _selectedMealTiming = 'After Lunch';
          }
          if (lowerInst.contains('bedtime')) {
            _selectedSlotLabel = _timeSlotOptions.last.label;
            _selectedTime = _defaultTimeForSlotLabel(_selectedSlotLabel);
          }
          _instructionsCtrl.text = result.instructions!;
        }
      });
    } catch (e) {
      debugPrint('AddMedicineDialog photo scan error: $e');
      if (mounted) {
        setState(() => _isScanning = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not scan image. Please try again.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dialogBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final textColor = isDark ? AppColors.textLight : AppColors.textDark;
    final subtextColor =
        isDark ? AppColors.textMutedDark : AppColors.textMutedLight;
    final inputBg = isDark ? const Color(0xFF0F172A) : AppColors.lightCardSubtle;
    final borderColor =
        isDark ? AppColors.darkBorder : AppColors.lightBorder;

    InputDecoration inputDecoration(String labelText) {
      return InputDecoration(
        labelText: labelText,
        labelStyle: TextStyle(fontSize: 13, color: subtextColor),
        filled: true,
        fillColor: inputBg,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide:
              const BorderSide(color: AppColors.secondaryTeal, width: 1.5),
        ),
      );
    }

    return AlertDialog(
      backgroundColor: dialogBg,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: borderColor, width: 1.0),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      actionsPadding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppColors.secondaryTeal.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.medication_rounded,
              color: AppColors.secondaryTeal,
              size: 22,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'add_prescription_title'.tr,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                color: textColor,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.secondaryTeal,
                        side: const BorderSide(color: AppColors.secondaryTeal),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _isScanning
                          ? null
                          : () => _scanMedicinePhoto(ImageSource.camera),
                      icon: _isScanning
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.camera_alt_rounded, size: 18),
                      label: Text(
                        _isScanning
                            ? 'Scanning photo...'
                            : 'Take photo of medicine',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Choose from gallery',
                    style: IconButton.styleFrom(
                      backgroundColor: inputBg,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: borderColor),
                      ),
                    ),
                    onPressed: _isScanning
                        ? null
                        : () => _scanMedicinePhoto(ImageSource.gallery),
                    icon: const Icon(
                      Icons.photo_library_outlined,
                      color: AppColors.secondaryTeal,
                      size: 20,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nameCtrl,
                style: TextStyle(color: textColor, fontSize: 14),
                decoration: inputDecoration(
                  '${'med_name'.tr} (e.g. Lisinopril)',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _dosageCtrl,
                style: TextStyle(color: textColor, fontSize: 14),
                decoration: inputDecoration(
                  '${'dosage'.tr} (e.g. 10mg Tablet)',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _stockCtrl,
                keyboardType: TextInputType.number,
                style: TextStyle(color: textColor, fontSize: 14),
                decoration: inputDecoration(
                  'Pill Supply / Quantity (e.g. 30)',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _timeSlotOptions.any((opt) => opt.label == _selectedSlotLabel)
                    ? _selectedSlotLabel
                    : _timeSlotOptions.first.label,
                isExpanded: true,
                dropdownColor: dialogBg,
                style: TextStyle(color: textColor, fontSize: 14),
                decoration: inputDecoration('Schedule Time Slot'),
                items: _timeSlotOptions
                    .map(
                      (opt) => DropdownMenuItem(
                        value: opt.label,
                        child: Text(
                          opt.label,
                          style: TextStyle(color: textColor),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (val) {
                  setState(() {
                    _selectedSlotLabel = val ?? _timeSlotOptions.first.label;
                    _selectedTime = _defaultTimeForSlotLabel(_selectedSlotLabel);
                  });
                },
              ),
              const SizedBox(height: 12),
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () async {
                  final picked = await showTimePicker(
                    context: context,
                    initialTime: _selectedTime,
                  );
                  if (picked != null && mounted) {
                    setState(() => _selectedTime = picked);
                  }
                },
                child: InputDecorator(
                  decoration: inputDecoration('Scheduled Clock Time'),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.access_time_rounded,
                            size: 18,
                            color: AppColors.secondaryTeal,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _formatTimeOfDay(_selectedTime),
                            style: TextStyle(
                              color: textColor,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        'Change',
                        style: TextStyle(
                          color: AppColors.secondaryTeal,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _selectedMealTiming,
                isExpanded: true,
                dropdownColor: dialogBg,
                style: TextStyle(color: textColor, fontSize: 14),
                decoration: inputDecoration('Meal Timing (Before / After)'),
                items: _mealTimingOptions
                    .map(
                      (m) => DropdownMenuItem(
                        value: m,
                        child: Text(
                          m,
                          style: TextStyle(color: textColor),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (val) {
                  setState(() {
                    _selectedMealTiming = val ?? _mealTimingOptions.first;
                  });
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _availableMembers.contains(_selectedMember)
                    ? _selectedMember
                    : _availableMembers.first,
                isExpanded: true,
                dropdownColor: dialogBg,
                style: TextStyle(color: textColor, fontSize: 14),
                decoration: inputDecoration('Family Member'),
                items: _availableMembers
                    .map(
                      (m) => DropdownMenuItem(
                        value: m,
                        child: Text(
                          m,
                          style: TextStyle(color: textColor),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (val) =>
                    _selectedMember = val ?? _availableMembers.first,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _frequencyType,
                isExpanded: true,
                dropdownColor: dialogBg,
                style: TextStyle(color: textColor, fontSize: 14),
                decoration: inputDecoration('Schedule Frequency'),
                items: _frequencyOptions
                    .map(
                      (f) => DropdownMenuItem(
                        value: f.value,
                        child: Text(
                          f.label,
                          style: TextStyle(color: textColor),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (val) {
                  setState(() {
                    _frequencyType = val ?? 'DAILY';
                  });
                },
              ),
              if (_frequencyType == 'WEEKLY') ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: List.generate(7, (idx) {
                      final dayNum = idx + 1;
                      final selected = _selectedWeekDays.contains(dayNum);
                      return FilterChip(
                        label: Text(
                          _weekDayLabels[idx],
                          style: TextStyle(
                            fontSize: 12,
                            color: selected ? Colors.white : textColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        selected: selected,
                        selectedColor: AppColors.secondaryTeal,
                        backgroundColor: inputBg,
                        checkmarkColor: Colors.white,
                        onSelected: (isOn) {
                          setState(() {
                            if (isOn) {
                              _selectedWeekDays.add(dayNum);
                            } else if (_selectedWeekDays.length > 1) {
                              _selectedWeekDays.remove(dayNum);
                            }
                          });
                        },
                      );
                    }),
                  ),
                ),
              ] else if (_frequencyType == 'MONTHLY') ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  initialValue: _selectedMonthDay,
                  isExpanded: true,
                  dropdownColor: dialogBg,
                  style: TextStyle(color: textColor, fontSize: 14),
                  decoration: inputDecoration('Day of Month'),
                  items: List.generate(31, (i) => i + 1)
                      .map(
                        (d) => DropdownMenuItem(
                          value: d,
                          child: Text(
                            'Day $d of every month',
                            style: TextStyle(color: textColor),
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _selectedMonthDay = val);
                  },
                ),
              ] else if (_frequencyType == 'CUSTOM') ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _customIntervalCtrl,
                  keyboardType: TextInputType.number,
                  style: TextStyle(color: textColor, fontSize: 14),
                  decoration: inputDecoration('Repeat every N days (e.g. 2)'),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: AppColors.secondaryTeal,
                      title: Text(
                        'Ongoing (no end date)',
                        style: TextStyle(fontSize: 13, color: textColor),
                      ),
                      value: _isOngoing,
                      onChanged: (v) {
                        setState(() => _isOngoing = v ?? true);
                      },
                    ),
                  ),
                  if (!_isOngoing)
                    SizedBox(
                      width: 96,
                      child: TextField(
                        controller: _durationDaysCtrl,
                        keyboardType: TextInputType.number,
                        style: TextStyle(color: textColor, fontSize: 14),
                        decoration: inputDecoration('Days'),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _instructionsCtrl,
                style: TextStyle(color: textColor, fontSize: 14),
                decoration: inputDecoration(
                  'Instructions (e.g. Take with water)',
                ),
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: subtextColor,
            padding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 10,
            ),
          ),
          onPressed: () => Navigator.pop(context),
          child: Text('cancel'.tr),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.secondaryTeal,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 10,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: _isSaving
              ? null
              : () async {
                  if (_nameCtrl.text.trim().isNotEmpty) {
                    setState(() => _isSaving = true);
                    final messenger = ScaffoldMessenger.of(context);
                    final nav = Navigator.of(context);
                    final medName = _nameCtrl.text.trim();
                    final medDosage = _dosageCtrl.text.trim().isEmpty
                        ? '1 dose'
                        : _dosageCtrl.text.trim();
                    final stock = int.tryParse(_stockCtrl.text.trim()) ?? 30;
                    final extraNote = _instructionsCtrl.text.trim();
                    final instructions = extraNote.isNotEmpty
                        ? '$_selectedMealTiming • $extraNote'
                        : _selectedMealTiming;
                    final resolvedTime = _formatTimeOfDay(_selectedTime);
                    final resolvedSlot = MedicineService.normalizeSlot(
                      _selectedSlotLabel,
                      time: resolvedTime,
                    );
                    final matchedMember =
                        FamilyService.getMemberByName(_selectedMember);
                    final now = DateTime.now();
                    final startDateStr =
                        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
                    int? durationDays;
                    String? endDateStr;
                    if (!_isOngoing) {
                      final parsedDays =
                          int.tryParse(_durationDaysCtrl.text.trim()) ?? 7;
                      durationDays = parsedDays < 1 ? 1 : parsedDays;
                      final endDt = now.add(Duration(days: durationDays - 1));
                      endDateStr =
                          '${endDt.year.toString().padLeft(4, '0')}-${endDt.month.toString().padLeft(2, '0')}-${endDt.day.toString().padLeft(2, '0')}';
                    }
                    final customInterval = _frequencyType == 'CUSTOM'
                        ? (int.tryParse(_customIntervalCtrl.text.trim()) ?? 2)
                              .clamp(1, 365)
                        : null;
                    final success = await MedicineService.addMedicine(
                      MedicineModel(
                        id: IdUtils.newUuid(),
                        name: medName,
                        dosage: medDosage,
                        time: resolvedTime,
                        slot: resolvedSlot,
                        forWhom: _selectedMember,
                        memberId: matchedMember?.id,
                        instructions: instructions,
                        remainingStock: stock,
                        totalStock: stock,
                        colorValue: matchedMember != null
                            ? matchedMember.color.toARGB32()
                            : 0xFF2563EB,
                        frequencyType: _frequencyType,
                        startDate: startDateStr,
                        durationDays: durationDays,
                        endDate: endDateStr,
                        weekDays: _frequencyType == 'WEEKLY'
                            ? (_selectedWeekDays.toList()..sort())
                            : const [],
                        monthDay:
                            _frequencyType == 'MONTHLY' ? _selectedMonthDay : null,
                        customIntervalDays: customInterval,
                      ),
                    );
                    if (mounted) {
                      if (success) {
                        nav.pop(resolvedSlot);
                        final msg = SyncQueueService.lastOperationQueuedOffline
                            ? 'Saved on this device. Will upload when possible.'
                            : 'Prescription added for $_selectedMember';
                        messenger.showSnackBar(
                          SnackBar(content: Text(msg)),
                        );
                      } else {
                        setState(() => _isSaving = false);
                        messenger.showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Could not save. Please try again.',
                            ),
                          ),
                        );
                      }
                    }
                  }
                },
          child: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(
                  'save_dose'.tr,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
        ),
      ],
    );
  }
}
