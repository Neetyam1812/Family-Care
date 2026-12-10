import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:familycare/core/constants/app_colors.dart';
import 'package:familycare/core/utils/device_utils.dart';
import 'package:familycare/models/family_member_model.dart';
import 'package:familycare/services/family_service.dart';
import 'package:familycare/services/language_service.dart';

class EditMemberDialog {
  static Future<bool?> show(BuildContext context, FamilyMemberModel member) {
    DeviceUtils.hapticLight();
    return showDialog<bool>(
      context: context,
      builder: (ctx) => _EditMemberDialogWidget(member: member),
    );
  }
}

class _EditMemberDialogWidget extends StatefulWidget {
  final FamilyMemberModel member;

  const _EditMemberDialogWidget({required this.member});

  @override
  State<_EditMemberDialogWidget> createState() => _EditMemberDialogWidgetState();
}

class _EditMemberDialogWidgetState extends State<_EditMemberDialogWidget> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _ageCtrl;
  late final TextEditingController _allergyCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _accessPhoneCtrl;
  late String _bloodGroup;
  late String _relation;
  bool _giveAppAccess = false;

  String? _nameError;
  String? _phoneError;
  String? _ageError;
  String? _accessError;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.member.name);
    _phoneCtrl = TextEditingController(
      text: widget.member.contactNumber.isNotEmpty
          ? widget.member.contactNumber
          : widget.member.emergencyPhone,
    );
    _ageCtrl = TextEditingController(
      text: widget.member.age > 0 ? widget.member.age.toString() : '',
    );
    _allergyCtrl = TextEditingController(
      text: widget.member.allergies.join(', '),
    );
    _emailCtrl = TextEditingController(text: widget.member.email ?? '');
    _accessPhoneCtrl = TextEditingController(text: widget.member.phone ?? '');
    _giveAppAccess = widget.member.accessStatus == 'INVITED' ||
        widget.member.accessStatus == 'ACTIVE';

    const bloodTypes = ['A+', 'A-', 'B+', 'B-', 'O+', 'O-', 'AB+', 'AB-'];
    _bloodGroup = bloodTypes.contains(widget.member.bloodType)
        ? widget.member.bloodType
        : 'O+';

    const relations = [
      'Parent',
      'Grandparent',
      'Spouse',
      'Child',
      'Sibling',
      'Other',
    ];
    _relation = relations.contains(widget.member.relation)
        ? widget.member.relation
        : 'Other';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _ageCtrl.dispose();
    _allergyCtrl.dispose();
    _emailCtrl.dispose();
    _accessPhoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleSave() async {
    final cleanName = _nameCtrl.text.trim();
    final cleanPhone = _phoneCtrl.text.trim();
    final cleanAge = _ageCtrl.text.trim();

    bool hasError = false;
    setState(() {
      _nameError = null;
      _phoneError = null;
      _ageError = null;
      _accessError = null;
    });

    if (cleanName.isEmpty) {
      _nameError = 'Full name is required';
      hasError = true;
    }

    if (cleanPhone.isEmpty) {
      _phoneError = 'Contact number is required';
      hasError = true;
    } else if (!FamilyMemberModel.isValidPhone(cleanPhone)) {
      _phoneError = 'Enter a valid phone number (e.g. +91 98765 43210)';
      hasError = true;
    }

    if (cleanAge.isNotEmpty) {
      final ageVal = int.tryParse(cleanAge);
      if (ageVal == null || ageVal < 0 || ageVal > 130) {
        _ageError = 'Enter a valid age (0-130)';
        hasError = true;
      }
    }

    final cleanAccessEmail = _emailCtrl.text.trim();
    final cleanAccessPhone = _accessPhoneCtrl.text.trim();
    if (_giveAppAccess) {
      if (cleanAccessEmail.isEmpty && cleanAccessPhone.isEmpty) {
        _accessError = 'Enter email or mobile number for app access';
        hasError = true;
      } else if (cleanAccessEmail.isNotEmpty &&
          !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(cleanAccessEmail)) {
        _accessError = 'Enter a valid email address';
        hasError = true;
      } else if (cleanAccessPhone.isNotEmpty &&
          !FamilyMemberModel.isValidPhone(cleanAccessPhone)) {
        _accessError = 'Enter a valid mobile number with country code';
        hasError = true;
      }
    }

    if (hasError) {
      setState(() {});
      return;
    }

    setState(() => _isSaving = true);

    final allergies = _allergyCtrl.text
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final updated = widget.member.copyWith(
      name: cleanName,
      emergencyPhone: cleanPhone,
      contactNumber: cleanPhone,
      age: int.tryParse(cleanAge) ?? widget.member.age,
      bloodType: _bloodGroup,
      relation: _relation,
      allergies: allergies,
      email: cleanAccessEmail.isNotEmpty ? cleanAccessEmail : widget.member.email,
      phone: cleanAccessPhone.isNotEmpty ? cleanAccessPhone : widget.member.phone,
      accessStatus: _giveAppAccess
          ? (widget.member.accessStatus == 'ACTIVE' ? 'ACTIVE' : 'INVITED')
          : 'NONE',
    );

    final success = await FamilyService.updateMember(updated);
    if (!mounted) return;

    if (success) {
      Navigator.pop(context, true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${updated.name} updated successfully'),
          backgroundColor: AppColors.primaryBlue,
        ),
      );
    } else {
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to update member. Permission denied.'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dialogBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final textColor = isDark ? AppColors.textLight : AppColors.textDark;
    final subtextColor =
        isDark ? AppColors.textMutedDark : AppColors.textMutedLight;

    return AlertDialog(
      backgroundColor: dialogBg,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppColors.primaryBlue.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.edit_rounded,
              color: AppColors.primaryBlue,
              size: 22,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Edit Member',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: textColor,
              ),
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
              TextField(
                controller: _nameCtrl,
                decoration: InputDecoration(
                  labelText: 'Full Name',
                  errorText: _nameError,
                  prefixIcon: const Icon(Icons.person_outline_rounded),
                ),
                onChanged: (_) {
                  if (_nameError != null) {
                    setState(() => _nameError = null);
                  }
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _phoneCtrl,
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.deny(RegExp(r'[a-zA-Z]')),
                  FilteringTextInputFormatter.allow(RegExp(r'[\d\s+\-()]')),
                ],
                decoration: InputDecoration(
                  labelText: 'Contact Number',
                  hintText: '+91 XXXXX XXXXX',
                  errorText: _phoneError,
                  prefixIcon: const Icon(Icons.phone_outlined),
                ),
                onChanged: (_) {
                  if (_phoneError != null) {
                    setState(() => _phoneError = null);
                  }
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ageCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      decoration: InputDecoration(
                        labelText: 'Age',
                        errorText: _ageError,
                        prefixIcon: const Icon(Icons.cake_outlined),
                      ),
                      onChanged: (_) {
                        if (_ageError != null) {
                          setState(() => _ageError = null);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      dropdownColor: dialogBg,
                      initialValue: _bloodGroup,
                      items: const [
                        'A+',
                        'A-',
                        'B+',
                        'B-',
                        'O+',
                        'O-',
                        'AB+',
                        'AB-',
                      ].map(
                        (bg) => DropdownMenuItem(
                          value: bg,
                          child: Text(bg, overflow: TextOverflow.ellipsis),
                        ),
                      ).toList(),
                      onChanged: (val) => setState(() => _bloodGroup = val ?? 'O+'),
                      decoration: const InputDecoration(
                        labelText: 'Blood Type',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                isExpanded: true,
                dropdownColor: dialogBg,
                initialValue: _relation,
                items: const [
                  'Parent',
                  'Grandparent',
                  'Spouse',
                  'Child',
                  'Sibling',
                  'Other',
                ].map(
                  (r) => DropdownMenuItem(
                    value: r,
                    child: Text(r, overflow: TextOverflow.ellipsis),
                  ),
                ).toList(),
                onChanged: (val) => setState(() => _relation = val ?? 'Parent'),
                decoration: const InputDecoration(
                  labelText: 'Family Relationship',
                ),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Give app access'),
                value: _giveAppAccess,
                activeThumbColor: AppColors.secondaryTeal,
                onChanged: (v) => setState(() {
                  _giveAppAccess = v;
                  _accessError = null;
                }),
              ),
              if (_giveAppAccess) ...[
                TextField(
                  controller: _emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Email (optional)',
                    prefixIcon: Icon(Icons.email_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _accessPhoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Mobile with country code (optional)',
                    hintText: '+91 98765 43210',
                    prefixIcon: Icon(Icons.smartphone_rounded),
                  ),
                ),
                if (_accessError != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _accessError!,
                    style: const TextStyle(fontSize: 12, color: AppColors.danger),
                  ),
                ],
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _allergyCtrl,
                decoration: const InputDecoration(
                  labelText: 'Known Allergies (comma-separated)',
                  hintText: 'e.g. Penicillin, Peanuts',
                  prefixIcon: Icon(Icons.warning_amber_rounded),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: subtextColor),
          onPressed: _isSaving ? null : () => Navigator.pop(context, false),
          child: Text('cancel'.tr),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primaryBlue,
            foregroundColor: Colors.white,
          ),
          onPressed: _isSaving ? null : _handleSave,
          child: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Save Changes'),
        ),
      ],
    );
  }
}
