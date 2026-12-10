import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:familycare/core/constants/app_colors.dart';
import 'package:familycare/core/utils/device_utils.dart';
import 'package:familycare/models/family_member_model.dart';
import 'package:familycare/models/medicine_model.dart';
import 'package:familycare/services/family_service.dart';
import 'package:familycare/services/language_service.dart';
import 'package:familycare/services/medicine_safety_service.dart';
import 'package:familycare/services/medicine_scan_service.dart';
import 'package:familycare/services/medicine_service.dart';
import 'package:familycare/services/senior_mode_service.dart';
import 'package:familycare/services/sync_queue_service.dart';
import 'package:familycare/core/utils/id_utils.dart';

enum _ScanStep { selectMember, capture, analyzing, failedOcr, confirmEdit }

class AiPrescriptionScannerModal extends StatefulWidget {
  final VoidCallback? onScanComplete;
  final String? initialMemberName;

  const AiPrescriptionScannerModal({
    super.key,
    this.onScanComplete,
    this.initialMemberName,
  });

  static void show(
    BuildContext context, {
    VoidCallback? onScanComplete,
    String? initialMemberName,
  }) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AiPrescriptionScannerModal(
        onScanComplete: onScanComplete,
        initialMemberName: initialMemberName,
      ),
    );
  }

  @override
  State<AiPrescriptionScannerModal> createState() =>
      _AiPrescriptionScannerModalState();
}

class _AiPrescriptionScannerModalState extends State<AiPrescriptionScannerModal>
    with SingleTickerProviderStateMixin {
  late AnimationController _laserController;
  final ImagePicker _picker = ImagePicker();

  _ScanStep _currentStep = _ScanStep.selectMember;
  FamilyMemberModel? _selectedMember;
  File? _capturedImage;

  // Form Controllers
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _dosageController = TextEditingController();
  final TextEditingController _instructionsController = TextEditingController();
  final TextEditingController _stockController = TextEditingController(
    text: '30',
  );
  final TextEditingController _expiryController = TextEditingController();

  String _selectedSlot = 'Morning';
  TimeOfDay _selectedTime = const TimeOfDay(hour: 8, minute: 0);
  List<String> _candidateNames = [];
  List<MedicineSafetyWarning> _safetyWarnings = [];
  bool _isSaving = false;

  final List<String> _slots = ['Morning', 'Afternoon', 'Evening', 'Night'];

  @override
  void initState() {
    super.initState();
    _laserController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );

    _initSelectedMember();

    // Re-check allergy warnings when user modifies medicine name
    _nameController.addListener(_evaluateSafety);
    _expiryController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  void _initSelectedMember() {
    final members = FamilyService.currentMembers;
    if (members.isEmpty) return;

    if (widget.initialMemberName != null &&
        widget.initialMemberName!.isNotEmpty) {
      final found = members.firstWhere(
        (m) => m.name.toLowerCase() == widget.initialMemberName!.toLowerCase(),
        orElse: () => members.first,
      );
      _selectedMember = found;
    } else {
      _selectedMember = members.first;
    }
  }

  @override
  void dispose() {
    _laserController.dispose();
    _nameController.dispose();
    _dosageController.dispose();
    _instructionsController.dispose();
    _stockController.dispose();
    _expiryController.dispose();
    super.dispose();
  }

  void _evaluateSafety() {
    if (_selectedMember == null) return;
    final name = _nameController.text.trim();
    final warnings = MedicineSafetyService.checkAllergies(
      medicineName: name,
      member: _selectedMember!,
    );
    if (mounted) {
      setState(() {
        _safetyWarnings = warnings;
      });
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      DeviceUtils.hapticMedium();
      final XFile? pickedFile = await _picker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1280,
        maxHeight: 1280,
      );

      if (pickedFile == null) return;

      final file = File(pickedFile.path);
      setState(() {
        _capturedImage = file;
        _currentStep = _ScanStep.analyzing;
      });

      _startScan(file);
    } catch (_) {
      DeviceUtils.hapticLight();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('scan_camera_error'.tr),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  Future<void> _startScan(File file) async {
    _laserController.repeat(reverse: true);
    DeviceUtils.hapticMedium();

    try {
      final result = await MedicineScanService.scanImage(file);

      if (!mounted) return;
      _laserController.stop();

      if (result.isEmpty ||
          (result.medicineName.isEmpty && result.rawText.isEmpty)) {
        DeviceUtils.hapticLight();
        setState(() {
          _currentStep = _ScanStep.failedOcr;
        });
        return;
      }

      DeviceUtils.hapticSuccess();
      _nameController.text = result.medicineName;

      final dosageText = result.strength.isNotEmpty
          ? (result.form != null
                ? '${result.strength} ${result.form}'
                : result.strength)
          : (result.form ?? '1 dose');
      _dosageController.text = dosageText;

      _instructionsController.text =
          result.instructions ?? 'Take as directed by your doctor';
      if (result.instructions != null &&
          result.instructions!.toLowerCase().contains('bedtime')) {
        _selectedSlot = 'Night';
        _selectedTime = MedicineService.defaultTimeOfDayForSlot('Night');
      }
      _expiryController.text = result.expiry ?? '';
      _candidateNames = result.candidateNames;

      _evaluateSafety();

      setState(() {
        _currentStep = _ScanStep.confirmEdit;
      });
    } catch (_) {
      if (!mounted) return;
      _laserController.stop();
      setState(() {
        _currentStep = _ScanStep.failedOcr;
      });
    }
  }

  void _onSlotChanged(String newSlot) {
    setState(() {
      _selectedSlot = newSlot;
      _selectedTime = MedicineService.defaultTimeOfDayForSlot(newSlot);
    });
  }

  Future<void> _pickTime() async {
    DeviceUtils.hapticLight();
    final picked = await showTimePicker(
      context: context,
      initialTime: _selectedTime,
    );
    if (picked != null && mounted) {
      setState(() => _selectedTime = picked);
    }
  }

  String _formatTimeOfDay(TimeOfDay time) {
    final hour = time.hourOfPeriod == 0 ? 12 : time.hourOfPeriod;
    final minute = time.minute.toString().padLeft(2, '0');
    final period = time.period == DayPeriod.am ? 'AM' : 'PM';
    return '$hour:$minute $period';
  }

  bool _isDateExpired(String expiryText) {
    try {
      final clean = expiryText.trim();
      final parts = clean.split(RegExp(r'[\/\-\.]'));
      if (parts.length == 2) {
        final month = int.tryParse(parts[0]);
        var year = int.tryParse(parts[1]);
        if (month != null && year != null) {
          if (year < 100) year += 2000;
          final now = DateTime.now();
          if (year < now.year) return true;
          if (year == now.year && month < now.month) return true;
        }
      } else if (parts.length == 3) {
        var year = int.tryParse(parts[2]);
        final month = int.tryParse(parts[1]);
        if (year != null && month != null) {
          if (year < 100) year += 2000;
          final now = DateTime.now();
          if (year < now.year) return true;
          if (year == now.year && month < now.month) return true;
        }
      }
    } catch (e) {
      debugPrint('AiPrescriptionScannerModal._isExpired: $e');
    }
    return false;
  }

  Future<void> _savePrescription() async {
    if (_nameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a medicine name')),
      );
      return;
    }

    final hasHighAllergy = _safetyWarnings.any((w) => w.isHigh);
    if (hasHighAllergy) {
      DeviceUtils.hapticHeavy();
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: Color(0xFFEF4444)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'scan_allergy_warning_dialog_title'.tr,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            'scan_allergy_warning_dialog_msg'.tr,
            style: const TextStyle(fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('cancel'.tr),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFEF4444),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('scan_save_anyway'.tr),
            ),
          ],
        ),
      );

      if (confirmed != true) return;
    }

    setState(() => _isSaving = true);

    final targetMember = _selectedMember?.name ??
        (FamilyService.currentMembers.isNotEmpty
            ? FamilyService.currentMembers.first.name
            : 'Family Member');
    final targetMemberId = _selectedMember?.id;
    final medName = _nameController.text.trim();
    final dosage = _dosageController.text.trim().isNotEmpty
        ? _dosageController.text.trim()
        : '1 dose';
    final instructions = _instructionsController.text.trim().isNotEmpty
        ? _instructionsController.text.trim()
        : 'Take as directed by your doctor';
    final stock = int.tryParse(_stockController.text.trim()) ?? 30;

    final newMed = MedicineModel(
      id: IdUtils.newUuid(),
      name: medName,
      dosage: dosage,
      time: _formatTimeOfDay(_selectedTime),
      slot: _selectedSlot,
      forWhom: targetMember,
      memberId: targetMemberId,
      instructions: instructions,
      remainingStock: stock,
      totalStock: stock,
      colorValue: _selectedMember != null
          ? _selectedMember!.color.toARGB32()
          : 0xFF2563EB,
    );

    final success = await MedicineService.addMedicine(newMed);

    if (!mounted) return;
    if (success) {
      DeviceUtils.hapticSuccess();
      Navigator.pop(context);
      widget.onScanComplete?.call();

      final msg = SyncQueueService.lastOperationQueuedOffline
          ? 'Saved on this device. Will upload when possible.'
          : '$medName (${'scan_saved_success'.tr})';

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.success,
          content: Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  msg,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not save. Please try again.'),
        ),
      );
    }
  }

  void _onBackPressed() {
    DeviceUtils.hapticLight();
    setState(() {
      switch (_currentStep) {
        case _ScanStep.capture:
          _currentStep = _ScanStep.selectMember;
          break;
        case _ScanStep.failedOcr:
          _currentStep = _ScanStep.capture;
          break;
        case _ScanStep.confirmEdit:
          _currentStep = _ScanStep.capture;
          break;
        default:
          Navigator.pop(context);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final textColor = isDark ? Colors.white : AppColors.textPrimaryLight;
    final subtextColor = isDark
        ? AppColors.textMutedDark
        : AppColors.textMutedLight;

    return ValueListenableBuilder<bool>(
      valueListenable: SeniorModeService.seniorModeNotifier,
      builder: (context, isSenior, _) {
        return Container(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 16,
            bottom: MediaQuery.of(context).viewInsets.bottom + 20,
          ),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Drag Handle
                  Center(
                    child: Container(
                      width: 44,
                      height: 5,
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),

                  // Header Row with Title & Close
                  Row(
                    children: [
                      if (_currentStep != _ScanStep.selectMember &&
                          _currentStep != _ScanStep.analyzing)
                        IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          icon: const Icon(Icons.arrow_back_rounded),
                          onPressed: _onBackPressed,
                        ),
                      if (_currentStep != _ScanStep.selectMember &&
                          _currentStep != _ScanStep.analyzing)
                        const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.secondaryTeal.withValues(
                            alpha: 0.15,
                          ),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.document_scanner_rounded,
                          color: AppColors.secondaryTeal,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'scan_title'.tr,
                          style: TextStyle(
                            fontSize: isSenior ? 20 : 18,
                            fontWeight: FontWeight.bold,
                            color: textColor,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'scan_subtitle'.tr,
                    style: TextStyle(
                      fontSize: isSenior ? 13 : 12,
                      color: subtextColor,
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Step Content Router
                  _buildStepContent(isDark, textColor, subtextColor, isSenior),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildStepContent(
    bool isDark,
    Color textColor,
    Color subtextColor,
    bool isSenior,
  ) {
    switch (_currentStep) {
      case _ScanStep.selectMember:
        return _buildStep1SelectMember(
          isDark,
          textColor,
          subtextColor,
          isSenior,
        );
      case _ScanStep.capture:
        return _buildStep2Capture(isDark, textColor, subtextColor, isSenior);
      case _ScanStep.analyzing:
        return _buildStep3Analyzing(isDark, textColor, subtextColor, isSenior);
      case _ScanStep.failedOcr:
        return _buildFailedOcrView(isDark, textColor, subtextColor, isSenior);
      case _ScanStep.confirmEdit:
        return _buildStep4ConfirmEdit(
          isDark,
          textColor,
          subtextColor,
          isSenior,
        );
    }
  }

  // ===========================================================================
  // STEP 1 - WHO IS THIS FOR?
  // ===========================================================================
  Widget _buildStep1SelectMember(
    bool isDark,
    Color textColor,
    Color subtextColor,
    bool isSenior,
  ) {
    final members = FamilyService.currentMembers;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'scan_step_who'.tr,
          style: TextStyle(
            fontSize: isSenior ? 16 : 14,
            fontWeight: FontWeight.bold,
            color: textColor,
          ),
        ),
        const SizedBox(height: 12),

        // Member Selection Horizontal Chips
        SizedBox(
          height: isSenior ? 58 : 52,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: members.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, idx) {
              final member = members[idx];
              final isSelected = _selectedMember?.id == member.id;
              return GestureDetector(
                onTap: () {
                  DeviceUtils.hapticLight();
                  setState(() {
                    _selectedMember = member;
                    _evaluateSafety();
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding: EdgeInsets.symmetric(
                    horizontal: isSenior ? 14 : 12,
                    vertical: isSenior ? 8 : 6,
                  ),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? member.color.withValues(alpha: 0.16)
                        : (isDark
                              ? const Color(0xFF132238)
                              : Colors.grey.shade100),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isSelected
                          ? member.color
                          : (isDark
                                ? const Color(0xFF1E293B)
                                : AppColors.lightBorder),
                      width: isSelected ? 2 : 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                        radius: isSenior ? 16 : 13,
                        backgroundColor: member.color.withValues(alpha: 0.25),
                        child: Icon(
                          member.icon,
                          color: member.color,
                          size: isSenior ? 18 : 15,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            member.name,
                            style: TextStyle(
                              fontSize: isSenior ? 14 : 12,
                              fontWeight: FontWeight.bold,
                              color: isSelected ? member.color : textColor,
                            ),
                          ),
                          Text(
                            '${member.relation} • ${member.age} yrs',
                            style: TextStyle(fontSize: 10, color: subtextColor),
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

        const SizedBox(height: 16),

        // Show Selected Member's Allergies
        if (_selectedMember != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark ? Colors.white10 : AppColors.lightBorder,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _selectedMember!.allergies.isEmpty
                          ? Icons.check_circle_rounded
                          : Icons.warning_amber_rounded,
                      color: _selectedMember!.allergies.isEmpty
                          ? AppColors.success
                          : const Color(0xFFEF4444),
                      size: 16,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${_selectedMember!.name}\'s ${'scan_allergies'.tr}:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: textColor,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (_selectedMember!.allergies.isEmpty ||
                    (_selectedMember!.allergies.length == 1 &&
                        _selectedMember!.allergies.first.toLowerCase() ==
                            'none'))
                  Text(
                    'scan_no_allergies'.tr,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.success,
                    ),
                  )
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: _selectedMember!.allergies.map((allergy) {
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(
                            0xFFEF4444,
                          ).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: const Color(
                              0xFFEF4444,
                            ).withValues(alpha: 0.3),
                          ),
                        ),
                        child: Text(
                          allergy,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFFEF4444),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],

        // Continue Button
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primaryBlue,
            foregroundColor: Colors.white,
            padding: EdgeInsets.symmetric(vertical: isSenior ? 18 : 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          onPressed: () {
            DeviceUtils.hapticLight();
            setState(() => _currentStep = _ScanStep.capture);
          },
          icon: const Icon(Icons.arrow_forward_rounded),
          label: Text(
            'scan_continue'.tr,
            style: TextStyle(
              fontSize: isSenior ? 16 : 14,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // STEP 2 - CAPTURE (CAMERA / GALLERY)
  // ===========================================================================
  Widget _buildStep2Capture(
    bool isDark,
    Color textColor,
    Color subtextColor,
    bool isSenior,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Target Member Pill
        if (_selectedMember != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: _selectedMember!.color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  _selectedMember!.icon,
                  color: _selectedMember!.color,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Medication for: ${_selectedMember!.name}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: _selectedMember!.color,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      setState(() => _currentStep = _ScanStep.selectMember),
                  child: const Text('Change', style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
          ),

        // Viewfinder Scanner Box
        Container(
          height: 190,
          decoration: BoxDecoration(
            color: const Color(0xFF070F1E),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white24, width: 2),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.camera_alt_outlined,
                      size: 46,
                      color: AppColors.secondaryTeal,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'scan_tip'.tr,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),

              // Corner Crosshairs
              _buildCornerCrosshairs(),
            ],
          ),
        ),

        const SizedBox(height: 18),

        // Action Buttons
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primaryBlue,
            foregroundColor: Colors.white,
            padding: EdgeInsets.symmetric(vertical: isSenior ? 18 : 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          onPressed: () => _pickImage(ImageSource.camera),
          icon: const Icon(Icons.camera_alt_rounded),
          label: Text(
            isSenior ? 'scan_senior_take_photo'.tr : 'scan_take_photo'.tr,
            style: TextStyle(
              fontSize: isSenior ? 16 : 14,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.symmetric(vertical: isSenior ? 16 : 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          onPressed: () => _pickImage(ImageSource.gallery),
          icon: const Icon(Icons.photo_library_rounded),
          label: Text(
            isSenior ? 'scan_senior_gallery'.tr : 'scan_choose_gallery'.tr,
            style: TextStyle(
              fontSize: isSenior ? 15 : 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // STEP 3 - ANALYZING / OCR RUNNING
  // ===========================================================================
  Widget _buildStep3Analyzing(
    bool isDark,
    Color textColor,
    Color subtextColor,
    bool isSenior,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Viewfinder with Captured Image & Laser Beam Sweep
        Container(
          height: 220,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: const Color(0xFF070F1E),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.secondaryTeal, width: 2),
          ),
          child: Stack(
            fit: StackFit.expand,
            alignment: Alignment.center,
            children: [
              if (_capturedImage != null)
                Image.file(_capturedImage!, fit: BoxFit.cover),

              // Dark overlay to accentuate laser
              Container(color: Colors.black.withValues(alpha: 0.2)),

              // Animated Laser Sweep
              AnimatedBuilder(
                animation: _laserController,
                builder: (context, _) {
                  return Positioned(
                    top: 10 + (_laserController.value * 190),
                    left: 10,
                    right: 10,
                    child: Container(
                      height: 3,
                      decoration: BoxDecoration(
                        color: AppColors.secondaryTeal,
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.secondaryTeal.withValues(
                              alpha: 0.9,
                            ),
                            blurRadius: 10,
                            spreadRadius: 3,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),

              // Corner Crosshairs
              _buildCornerCrosshairs(),
            ],
          ),
        ),

        const SizedBox(height: 20),

        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: AppColors.secondaryTeal,
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                'scan_analyzing'.tr,
                style: TextStyle(
                  fontSize: isSenior ? 16 : 14,
                  fontWeight: FontWeight.bold,
                  color: textColor,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  // ===========================================================================
  // FAILED OCR STATE
  // ===========================================================================
  Widget _buildFailedOcrView(
    bool isDark,
    Color textColor,
    Color subtextColor,
    bool isSenior,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFFEF4444).withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: const Color(0xFFEF4444).withValues(alpha: 0.3),
            ),
          ),
          child: Column(
            children: [
              const Icon(
                Icons.info_outline_rounded,
                color: Color(0xFFEF4444),
                size: 36,
              ),
              const SizedBox(height: 10),
              Text(
                'scan_failed_title'.tr,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFEF4444),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'scan_failed_msg'.tr,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: subtextColor),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  padding: EdgeInsets.symmetric(vertical: isSenior ? 16 : 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () => _pickImage(ImageSource.camera),
                child: Text('scan_retake'.tr),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryBlue,
                  foregroundColor: Colors.white,
                  padding: EdgeInsets.symmetric(vertical: isSenior ? 16 : 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () {
                  DeviceUtils.hapticLight();
                  setState(() => _currentStep = _ScanStep.confirmEdit);
                },
                child: Text('scan_enter_manually'.tr),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ===========================================================================
  // STEP 4 - CONFIRM & EDIT PRESCRIPTION
  // ===========================================================================
  Widget _buildStep4ConfirmEdit(
    bool isDark,
    Color textColor,
    Color subtextColor,
    bool isSenior,
  ) {
    final hasHighAllergy = _safetyWarnings.any((w) => w.isHigh);
    final isExpired =
        _expiryController.text.isNotEmpty &&
        _isDateExpired(_expiryController.text);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Safety Warnings
        if (_safetyWarnings.isNotEmpty) ...[
          ..._safetyWarnings.map((warning) {
            final isHigh = warning.isHigh;
            final warnColor = isHigh
                ? const Color(0xFFEF4444)
                : const Color(0xFFF59E0B);
            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: warnColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: warnColor.withValues(alpha: 0.4),
                  width: 1.5,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    isHigh ? Icons.warning_rounded : Icons.info_outline_rounded,
                    color: warnColor,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          warning.title,
                          style: TextStyle(
                            fontSize: isSenior ? 14 : 13,
                            fontWeight: FontWeight.bold,
                            color: warnColor,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          warning.message,
                          style: TextStyle(
                            fontSize: isSenior ? 13 : 12,
                            color: textColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
        ],

        // 2. Expiry Warning
        if (isExpired) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFDC2626).withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: const Color(0xFFDC2626).withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.event_busy_rounded,
                  color: Color(0xFFDC2626),
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'scan_expired_warning'.tr,
                    style: const TextStyle(
                      color: Color(0xFFDC2626),
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        // 3. Alternative Candidate Chips (if OCR found other names)
        if (_candidateNames.isNotEmpty) ...[
          Text(
            'scan_candidate_names'.tr,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: subtextColor,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _candidateNames.map((cand) {
              return ActionChip(
                label: Text(cand),
                labelStyle: TextStyle(
                  fontSize: isSenior ? 13 : 11,
                  color: AppColors.primaryBlue,
                ),
                backgroundColor: AppColors.primaryBlue.withValues(alpha: 0.12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                onPressed: () {
                  DeviceUtils.hapticLight();
                  _nameController.text = cand;
                  _evaluateSafety();
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
        ],

        // 4. Form Fields
        // Medicine Name
        TextField(
          controller: _nameController,
          style: TextStyle(
            fontSize: isSenior ? 16 : 14,
            fontWeight: FontWeight.bold,
          ),
          decoration: InputDecoration(
            labelText: 'scan_field_name'.tr,
            prefixIcon: const Icon(Icons.medication_rounded),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
        const SizedBox(height: 12),

        // Dosage / Strength
        TextField(
          controller: _dosageController,
          style: TextStyle(fontSize: isSenior ? 15 : 14),
          decoration: InputDecoration(
            labelText: 'scan_field_dosage'.tr,
            prefixIcon: const Icon(Icons.fitness_center_rounded),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
        const SizedBox(height: 12),

        // Slot & Specific Time Row
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _slots.contains(_selectedSlot)
                    ? _selectedSlot
                    : _slots.first,
                decoration: InputDecoration(
                  labelText: 'scan_field_slot'.tr,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                items: _slots
                    .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                    .toList(),
                onChanged: (val) {
                  if (val != null) _onSlotChanged(val);
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: InkWell(
                onTap: _pickTime,
                borderRadius: BorderRadius.circular(14),
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: 'scan_field_time'.tr,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _formatTimeOfDay(_selectedTime),
                        style: TextStyle(
                          fontSize: isSenior ? 15 : 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Icon(Icons.access_time_rounded, size: 18),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Stock & Expiry Row
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _stockController,
                keyboardType: TextInputType.number,
                style: TextStyle(fontSize: isSenior ? 15 : 14),
                decoration: InputDecoration(
                  labelText: 'scan_field_stock'.tr,
                  prefixIcon: const Icon(Icons.inventory_2_outlined),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _expiryController,
                style: TextStyle(fontSize: isSenior ? 15 : 14),
                decoration: InputDecoration(
                  labelText: 'scan_field_expiry'.tr,
                  hintText: 'MM/YYYY',
                  prefixIcon: const Icon(Icons.calendar_today_outlined),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Instructions
        TextField(
          controller: _instructionsController,
          style: TextStyle(fontSize: isSenior ? 14 : 13),
          decoration: InputDecoration(
            labelText: 'scan_field_instructions'.tr,
            prefixIcon: const Icon(Icons.description_outlined),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
        const SizedBox(height: 14),

        // Safety Disclaimer
        Text(
          'scan_disclaimer'.tr,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11,
            color: subtextColor,
            fontStyle: FontStyle.italic,
          ),
        ),
        const SizedBox(height: 16),

        // Save & Retake Buttons
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  padding: EdgeInsets.symmetric(vertical: isSenior ? 16 : 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () =>
                    setState(() => _currentStep = _ScanStep.capture),
                child: Text('scan_retake'.tr),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: hasHighAllergy
                      ? const Color(0xFFDC2626)
                      : AppColors.success,
                  foregroundColor: Colors.white,
                  padding: EdgeInsets.symmetric(vertical: isSenior ? 16 : 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: _isSaving ? null : _savePrescription,
                icon: Icon(
                  hasHighAllergy
                      ? Icons.warning_rounded
                      : Icons.check_circle_rounded,
                ),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    hasHighAllergy
                        ? 'scan_save_anyway'.tr
                        : (isSenior ? 'scan_senior_save'.tr : 'scan_save'.tr),
                    style: TextStyle(
                      fontSize: isSenior ? 16 : 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCornerCrosshairs() {
    return Positioned.fill(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            Align(
              alignment: Alignment.topLeft,
              child: Container(
                width: 18,
                height: 18,
                decoration: const BoxDecoration(
                  border: Border(
                    top: BorderSide(color: Colors.white60, width: 2),
                    left: BorderSide(color: Colors.white60, width: 2),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.topRight,
              child: Container(
                width: 18,
                height: 18,
                decoration: const BoxDecoration(
                  border: Border(
                    top: BorderSide(color: Colors.white60, width: 2),
                    right: BorderSide(color: Colors.white60, width: 2),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomLeft,
              child: Container(
                width: 18,
                height: 18,
                decoration: const BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: Colors.white60, width: 2),
                    left: BorderSide(color: Colors.white60, width: 2),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomRight,
              child: Container(
                width: 18,
                height: 18,
                decoration: const BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: Colors.white60, width: 2),
                    right: BorderSide(color: Colors.white60, width: 2),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
