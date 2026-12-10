import 'package:flutter/material.dart';
import 'package:familycare/core/constants/app_colors.dart';
import 'package:familycare/core/network/api_client.dart';
import 'package:familycare/core/utils/device_utils.dart';
import 'package:familycare/models/user_model.dart';
import 'package:familycare/screens/login_screen.dart';
import 'package:familycare/services/auth_service.dart';
import 'package:familycare/services/theme_service.dart';
import 'package:familycare/services/senior_mode_service.dart';
import 'package:familycare/services/language_service.dart';
import 'package:familycare/services/shake_detector_service.dart';
import 'package:familycare/services/settings_service.dart';
import 'package:familycare/services/notification_service.dart';
import 'package:familycare/widgets/family_care_logo.dart';
import 'package:familycare/widgets/status_chip.dart';
import 'package:familycare/widgets/help_support_modal.dart';
import 'package:familycare/widgets/language_selector_modal.dart';
import 'package:familycare/widgets/offline_vault_sheet.dart';
import 'package:familycare/services/sync_queue_service.dart';
import 'package:familycare/features/profile/presentation/screens/profile_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _notificationsEnabled = true;
  bool _alarmSound = true;
  String _currentApiUrl = ApiClient.baseUrl;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    if (!mounted) return;
    setState(() {
      _notificationsEnabled = SettingsService.medicineAlarmsEnabled;
      _alarmSound = SettingsService.soundHapticsEnabled;
      _currentApiUrl = ApiClient.baseUrl;
    });
  }

  void _showApiConfigDialog() async {
    final controller = TextEditingController(text: ApiClient.baseUrl);
    try {
      await showDialog(
        context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.dns_rounded, color: AppColors.primaryBlue),
            SizedBox(width: 8),
            Expanded(
              child: Text('Backend API Endpoint'),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            const Text(
              'Enter the address of your server.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              decoration: InputDecoration(
                labelText: 'Base URL',
                hintText: 'https://your-server.example.com',
                prefixIcon: const Icon(Icons.link_rounded),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryBlue,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              final newUrl = controller.text.trim();
              if (newUrl.isNotEmpty) {
                final messenger = ScaffoldMessenger.of(context);
                final nav = Navigator.of(ctx);
                await ApiClient.setBaseUrl(newUrl);
                if (mounted) {
                  setState(() => _currentApiUrl = newUrl);
                  nav.pop();
                  messenger.showSnackBar(
                    SnackBar(content: Text('API Base URL set to $newUrl')),
                  );
                }
              }
            },
            child: const Text('Save & Test'),
          ),
        ],
      ),
    );
    } finally {
      controller.dispose();
    }
  }

  void _showEmergencyContactDialog() async {
    final nameCtrl = TextEditingController(
      text: ShakeDetectorService.emergencyContactName,
    );
    final phoneCtrl = TextEditingController(
      text: ShakeDetectorService.emergencyPhoneNumber,
    );
    try {
      await showDialog(
        context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.contact_phone_rounded, color: AppColors.danger),
            SizedBox(width: 8),
            Expanded(
              child: Text('Emergency SOS Contact'),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            const Text(
              'Set the contact name and phone number notified when emergency SOS or physical shake is triggered.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: nameCtrl,
              decoration: InputDecoration(
                labelText: 'Contact Name',
                hintText: 'e.g. Primary Caregiver',
                prefixIcon: const Icon(Icons.person_outline),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: 'Phone Number',
                hintText: 'e.g. +1 (555) 234-5678',
                prefixIcon: const Icon(Icons.phone_outlined),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryBlue,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              final newName = nameCtrl.text.trim();
              final newPhone = phoneCtrl.text.trim();
              final messenger = ScaffoldMessenger.of(context);
              final nav = Navigator.of(ctx);
              await ShakeDetectorService.setEmergencyContact(
                name: newName,
                phone: newPhone,
              );
              if (mounted) {
                setState(() {});
                nav.pop();
                messenger.showSnackBar(
                  const SnackBar(
                    content: Text('Emergency contact saved successfully.'),
                  ),
                );
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    } finally {
      nameCtrl.dispose();
      phoneCtrl.dispose();
    }
  }

  Future<void> _proceedSignOut() async {
    DeviceUtils.hapticHeavy();

    // Smooth Locking Animation
    showDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.8),
      builder: (_) => Center(
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: AppColors.darkCard,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const FamilyCareLogo(size: 60),
              const SizedBox(height: 16),
              const Text(
                'Locking Health Vault...',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Syncing queue and saving state',
                style: TextStyle(
                  color: Colors.grey.shade400,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    await AuthService.signOut(keepLocalData: true);

    if (mounted) {
      Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 500),
          pageBuilder: (context, anim, secondaryAnimation) =>
              const LoginScreen(),
          transitionsBuilder:
              (context, anim, secondaryAnimation, child) =>
                  FadeTransition(opacity: anim, child: child),
        ),
        (route) => false,
      );
    }
  }

  void _confirmSignOut() {
    final pendingTotal =
        SyncQueueService.pendingCount + SyncQueueService.failedCount;

    if (pendingTotal > 0) {
      showDialog(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Row(
            children: [
              Icon(Icons.cloud_upload_rounded, color: AppColors.warning),
              SizedBox(width: 8),
              Expanded(child: Text('Unsynced Changes')),
            ],
          ),
          content: Text(
            '$pendingTotal changes haven\'t been uploaded yet. They stay on this device and upload automatically next time you sign in.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: Text('cancel'.tr),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.warning,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.pop(dialogCtx);
                _proceedSignOut();
              },
              child: const Text('Sign out anyway'),
            ),
          ],
        ),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.logout_rounded, color: AppColors.danger),
            const SizedBox(width: 8),
            Expanded(child: Text('lock_sign_out'.tr)),
          ],
        ),
        content: const Text(
          'Are you sure you want to lock the FamilyCare Vault and sign out of this device?',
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
            onPressed: () {
              Navigator.pop(dialogCtx);
              _proceedSignOut();
            },
            child: Text('sign_out'.tr),
          ),
        ],
      ),
    );
  }

  Future<void> _proceedRemoveLocalData() async {
    DeviceUtils.hapticHeavy();

    showDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.8),
      builder: (_) => Center(
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: AppColors.darkCard,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const FamilyCareLogo(size: 60),
              const SizedBox(height: 16),
              const Text(
                'Wiping Local Data...',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Removing device storage and queues',
                style: TextStyle(
                  color: Colors.grey.shade400,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    await AuthService.removeLocalData();

    if (mounted) {
      Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 500),
          pageBuilder: (context, anim, secondaryAnimation) =>
              const LoginScreen(),
          transitionsBuilder:
              (context, anim, secondaryAnimation, child) =>
                  FadeTransition(opacity: anim, child: child),
        ),
        (route) => false,
      );
    }
  }

  void _confirmRemoveLocalData() {
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.delete_forever_rounded, color: AppColors.danger),
            SizedBox(width: 8),
            Expanded(child: Text('Remove Local Data')),
          ],
        ),
        content: const Text(
          'This will sign you out and completely delete all health records, family members, medicines, and queues saved on this device.\n\nData already synced to your backend cloud account will remain safe.',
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
            onPressed: () {
              Navigator.pop(dialogCtx);
              final pendingTotal =
                  SyncQueueService.pendingCount + SyncQueueService.failedCount;

              if (pendingTotal > 0) {
                // Double confirmation if unsynced items exist
                showDialog(
                  context: context,
                  builder: (doubleCtx) => AlertDialog(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    title: const Row(
                      children: [
                        Icon(Icons.warning_amber_rounded, color: AppColors.danger),
                        SizedBox(width: 8),
                        Expanded(child: Text('Permanent Data Loss!')),
                      ],
                    ),
                    content: Text(
                      "You have $pendingTotal unsynced changes that haven't been uploaded to the backend server yet.\n\nDeleting local data now will PERMANENTLY DESTROY these $pendingTotal changes. Are you completely sure?",
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(doubleCtx),
                        child: const Text('Keep Data & Cancel'),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.danger,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () {
                          Navigator.pop(doubleCtx);
                          _proceedRemoveLocalData();
                        },
                        child: const Text('Delete Everything & Sign Out'),
                      ),
                    ],
                  ),
                );
              } else {
                _proceedRemoveLocalData();
              }
            },
            child: const Text('Continue'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? AppColors.darkCard : AppColors.lightCard;
    final textColor = isDark ? AppColors.textLight : AppColors.textDark;
    final subtextColor = isDark
        ? AppColors.textMutedDark
        : AppColors.textMutedLight;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBg : AppColors.lightBg,
      appBar: AppBar(
        title: Text(
          'settings_title'.tr,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // Splash Brand Logo Header
          Center(
            child: Column(
              children: [
                const FamilyCareLogo(size: 56),
                const SizedBox(height: 10),
                Text(
                  'FamilyCare HealthSphere',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Version 2.4.0 • Private Health Vault',
                  style: TextStyle(fontSize: 12, color: subtextColor),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),

          // Logged-in User Profile Header Card (Tappable with Chevron -> ProfileScreen)
          ValueListenableBuilder<UserModel>(
            valueListenable: AuthService.currentUserNotifier,
            builder: (context, user, _) {
              return Container(
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: isDark ? Colors.white10 : AppColors.lightBorder,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.03),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(18),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () {
                      DeviceUtils.hapticLight();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const ProfileScreen(),
                        ),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 26,
                            backgroundColor: AppColors.primaryBlue.withValues(
                              alpha: 0.15,
                            ),
                            backgroundImage: (user.avatarUrl != null &&
                                    user.avatarUrl!.isNotEmpty)
                                ? NetworkImage(user.avatarUrl!)
                                : null,
                            child: (user.avatarUrl == null ||
                                    user.avatarUrl!.isEmpty)
                                ? Text(
                                    user.name.isNotEmpty
                                        ? user.name[0].toUpperCase()
                                        : 'U',
                                    style: const TextStyle(
                                      color: AppColors.primaryBlue,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 20,
                                    ),
                                  )
                                : null,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  user.name,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: textColor,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  user.email,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: subtextColor,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 6),
                                StatusChip(
                                  label: user.friendlyRoleLabel,
                                  color: AppColors.secondaryTeal,
                                  fontSize: 12,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: subtextColor,
                            size: 24,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),

          const SizedBox(height: 8),

          // Section: Appearance & Language
          _buildSectionHeader('appearance_lang'.tr, textColor),
          const SizedBox(height: 10),
          Material(
            color: cardColor,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: isDark ? Colors.white10 : AppColors.lightBorder,
              ),
            ),
            child: Column(
              children: [
                ValueListenableBuilder<ThemeMode>(
                  valueListenable: ThemeService.themeModeNotifier,
                  builder: (context, mode, _) {
                    final isDarkMode = mode == ThemeMode.dark;
                    return SwitchListTile(
                      secondary: Icon(
                        isDarkMode
                            ? Icons.dark_mode_rounded
                            : Icons.light_mode_rounded,
                        color: AppColors.primaryBlue,
                      ),
                      title: Text(
                        'theme_mode'.tr,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: textColor,
                        ),
                      ),
                      subtitle: Text(
                        isDarkMode
                            ? 'theme_dark_subtitle'.tr
                            : 'theme_light_subtitle'.tr,
                        style: TextStyle(fontSize: 12, color: subtextColor),
                      ),
                      value: isDarkMode,
                      activeThumbColor: AppColors.secondaryTeal,
                      onChanged: (val) {
                        DeviceUtils.hapticSelection();
                        ThemeService.setThemeMode(
                          val ? ThemeMode.dark : ThemeMode.light,
                        );
                      },
                    );
                  },
                ),
                const Divider(height: 1, indent: 60),
                ValueListenableBuilder<String>(
                  valueListenable: LanguageService.languageNotifier,
                  builder: (context, currentLang, _) {
                    return ListTile(
                      leading: const Icon(
                        Icons.language_rounded,
                        color: AppColors.secondaryTeal,
                      ),
                      title: Text(
                        'language_title'.tr,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: textColor,
                        ),
                      ),
                      subtitle: Text(
                        '${LanguageService.getLanguageName(currentLang)} (${currentLang.toUpperCase()})',
                        style: TextStyle(fontSize: 12, color: subtextColor),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          StatusChip(
                            label: currentLang.toUpperCase(),
                            color: AppColors.secondaryTeal,
                            fontSize: 12,
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.chevron_right_rounded),
                        ],
                      ),
                      onTap: () {
                        DeviceUtils.hapticLight();
                        LanguageSelectorModal.show(context);
                      },
                    );
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),

          // Section: Accessibility & Senior Mode
          _buildSectionHeader('senior_care'.tr, textColor),
          const SizedBox(height: 10),
          Material(
            color: cardColor,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: isDark ? Colors.white10 : AppColors.lightBorder,
              ),
            ),
            child: ValueListenableBuilder<bool>(
              valueListenable: SeniorModeService.seniorModeNotifier,
              builder: (context, isSenior, _) {
                return SwitchListTile(
                  secondary: const Icon(
                    Icons.elderly_rounded,
                    color: AppColors.primaryBlue,
                    size: 26,
                  ),
                  title: Text(
                    'Senior Mode (Large Text & High Contrast)',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                  subtitle: Text(
                    isSenior
                        ? '30% text scaling & 2-button simplified navigation enabled'
                        : 'Standard multi-profile caregiver interface',
                    style: TextStyle(fontSize: 12, color: subtextColor),
                  ),
                  value: isSenior,
                  activeThumbColor: AppColors.secondaryTeal,
                  onChanged: (val) {
                    DeviceUtils.hapticSelection();
                    SeniorModeService.setSeniorMode(val);
                  },
                );
              },
            ),
          ),

          const SizedBox(height: 24),

          // Section: Security & Vault
          _buildSectionHeader('security_vault'.tr, textColor),
          const SizedBox(height: 10),
          Material(
            color: cardColor,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: isDark ? Colors.white10 : AppColors.lightBorder,
              ),
            ),
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(
                    Icons.lock_outline_rounded,
                    color: AppColors.primaryBlue,
                  ),
                  title: Text(
                    'Vault Storage',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                  subtitle: Text(
                    'Private On-Device Storage',
                    style: TextStyle(fontSize: 12, color: subtextColor),
                  ),
                  trailing: const StatusChip(
                    label: 'SECURE',
                    color: AppColors.success,
                    fontSize: 12,
                  ),
                ),
                const Divider(height: 1, indent: 60),
                ListTile(
                  leading: const Icon(
                    Icons.inventory_2_outlined,
                    color: AppColors.secondaryTeal,
                  ),
                  title: Text(
                    'Offline Health Vault',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                  subtitle: Text(
                    'Review offline status, sync queue & local files',
                    style: TextStyle(fontSize: 12, color: subtextColor),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    DeviceUtils.hapticLight();
                    OfflineVaultSheet.show(context);
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),

          // Section: Notifications & Alerts
          _buildSectionHeader('smart_notifications'.tr, textColor),
          const SizedBox(height: 10),
          Material(
            color: cardColor,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: isDark ? Colors.white10 : AppColors.lightBorder,
              ),
            ),
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(
                    Icons.notifications_active_outlined,
                    color: AppColors.warning,
                  ),
                  title: Text(
                    'Medicine Alarms',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                  subtitle: Text(
                    'Scheduled alerts for daily medication doses',
                    style: TextStyle(fontSize: 12, color: subtextColor),
                  ),
                  value: _notificationsEnabled,
                  activeThumbColor: AppColors.secondaryTeal,
                  onChanged: (val) async {
                    DeviceUtils.hapticSelection();
                    setState(() => _notificationsEnabled = val);
                    await SettingsService.setMedicineAlarms(val);
                    await NotificationService.rescheduleAll();
                  },
                ),
                if (AuthService.currentUser.isAdmin) ...[
                  const Divider(height: 1, indent: 60),
                  ValueListenableBuilder<String>(
                    valueListenable: SettingsService.alarmScopeNotifier,
                    builder: (context, scope, _) {
                      final isMine = scope == 'MINE';
                      return SwitchListTile(
                        secondary: const Icon(
                          Icons.person_pin_circle_outlined,
                          color: AppColors.secondaryTeal,
                        ),
                        title: Text(
                          'Alarm Only for My Medicines',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: textColor,
                          ),
                        ),
                        subtitle: Text(
                          isMine
                              ? 'Rings only for your own linked medicines'
                              : 'Rings for all family medicines (default)',
                          style: TextStyle(fontSize: 12, color: subtextColor),
                        ),
                        value: isMine,
                        activeThumbColor: AppColors.secondaryTeal,
                        onChanged: (val) async {
                          DeviceUtils.hapticSelection();
                          await SettingsService.setAlarmScope(
                            val ? 'MINE' : 'FAMILY',
                          );
                          await NotificationService.rescheduleAll();
                        },
                      );
                    },
                  ),
                ],
                const Divider(height: 1, indent: 60),
                SwitchListTile(
                  secondary: const Icon(
                    Icons.volume_up_outlined,
                    color: AppColors.primaryBlue,
                  ),
                  title: Text(
                    'Sound & Haptic Feedback',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                  subtitle: Text(
                    'Audio chimes and vibration on dose check',
                    style: TextStyle(fontSize: 12, color: subtextColor),
                  ),
                  value: _alarmSound,
                  activeThumbColor: AppColors.secondaryTeal,
                  onChanged: (val) async {
                    DeviceUtils.hapticSelection();
                    setState(() => _alarmSound = val);
                    await SettingsService.setSoundHaptics(val);
                  },
                ),
                const Divider(height: 1, indent: 60),
                ListTile(
                  leading: const Icon(
                    Icons.emergency_outlined,
                    color: AppColors.danger,
                  ),
                  title: Text(
                    'Emergency SOS Alerts',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                  subtitle: Text(
                    'Immediate audible siren on critical events',
                    style: TextStyle(fontSize: 12, color: subtextColor),
                  ),
                  trailing: const StatusChip(
                    label: 'ALWAYS ON',
                    color: AppColors.danger,
                    fontSize: 12,
                  ),
                ),
                const Divider(height: 1, indent: 60),
                ValueListenableBuilder<bool>(
                  valueListenable: ShakeDetectorService.isShakeEnabledNotifier,
                  builder: (context, shakeEnabled, _) {
                    final contactDesc =
                        ShakeDetectorService.emergencyContactName.isNotEmpty
                        ? '${ShakeDetectorService.emergencyContactName} ${ShakeDetectorService.emergencyPhoneNumber.isNotEmpty ? "(${ShakeDetectorService.emergencyPhoneNumber})" : ""}'
                        : 'configured emergency contact';
                    return SwitchListTile(
                      secondary: const Icon(
                        Icons.vibration_rounded,
                        color: AppColors.danger,
                      ),
                      title: Text(
                        'shake_to_sos'.tr,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: textColor,
                        ),
                      ),
                      subtitle: Text(
                        'Vigorously shake phone while the app is open to dispatch emergency alert to $contactDesc',
                        style: TextStyle(fontSize: 12, color: subtextColor),
                      ),
                      value: shakeEnabled,
                      activeThumbColor: AppColors.danger,
                      onChanged: (val) {
                        DeviceUtils.hapticSelection();
                        ShakeDetectorService.setShakeEnabled(val);
                      },
                    );
                  },
                ),
                const Divider(height: 1, indent: 60),
                ValueListenableBuilder<ShakeSensitivity>(
                  valueListenable: ShakeDetectorService.sensitivityNotifier,
                  builder: (context, sensitivity, _) {
                    return ListTile(
                      leading: const Icon(
                        Icons.speed_rounded,
                        color: AppColors.secondaryTeal,
                      ),
                      title: Text(
                        'Shake Sensitivity',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: textColor,
                        ),
                      ),
                      subtitle: Text(
                        sensitivity.label,
                        style: TextStyle(fontSize: 12, color: subtextColor),
                      ),
                      trailing: DropdownButton<ShakeSensitivity>(
                        value: sensitivity,
                        underline: const SizedBox.shrink(),
                        icon: const Icon(Icons.arrow_drop_down_rounded),
                        dropdownColor: cardColor,
                        items: ShakeSensitivity.values.map((s) {
                          return DropdownMenuItem<ShakeSensitivity>(
                            value: s,
                            child: Text(
                              s.name[0].toUpperCase() + s.name.substring(1),
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: textColor,
                              ),
                            ),
                          );
                        }).toList(),
                        onChanged: (newSens) {
                          if (newSens != null) {
                            DeviceUtils.hapticSelection();
                            ShakeDetectorService.setSensitivity(newSens);
                          }
                        },
                      ),
                    );
                  },
                ),
                const Divider(height: 1, indent: 60),
                ListTile(
                  leading: const Icon(
                    Icons.contact_phone_outlined,
                    color: AppColors.primaryBlue,
                  ),
                  title: Text(
                    'Emergency Contact',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                  subtitle: Text(
                    ShakeDetectorService.emergencyContactName.isNotEmpty
                        ? '${ShakeDetectorService.emergencyContactName} (${ShakeDetectorService.emergencyPhoneNumber.isNotEmpty ? ShakeDetectorService.emergencyPhoneNumber : "No phone set"})'
                        : 'Tap to configure emergency SOS recipient',
                    style: TextStyle(fontSize: 12, color: subtextColor),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right_rounded,
                    color: Colors.grey,
                  ),
                  onTap: _showEmergencyContactDialog,
                ),
                const Divider(height: 1, indent: 60),
                ListTile(
                  leading: const Icon(
                    Icons.touch_app_rounded,
                    color: AppColors.danger,
                  ),
                  title: Text(
                    'simulate_shake'.tr,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                  subtitle: Text(
                    'Test emergency dispatch without shaking physical device',
                    style: TextStyle(fontSize: 12, color: subtextColor),
                  ),
                  trailing: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.danger,
                      side: const BorderSide(color: AppColors.danger),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                    ),
                    onPressed: () =>
                        ShakeDetectorService.simulateShake(context),
                    child: Text(
                      'test_sos_btn'.tr,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),

          // Section: Help Desk & Web Support
          _buildSectionHeader('caregiver_portal'.tr, textColor),
          const SizedBox(height: 10),
          Material(
            color: cardColor,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: isDark ? Colors.white10 : AppColors.lightBorder,
              ),
            ),
            child: ListTile(
              leading: const Icon(
                Icons.support_agent_rounded,
                color: AppColors.secondaryTeal,
                size: 26,
              ),
              title: Text(
                'Report Issue / Contact Caregiver',
                style: TextStyle(fontWeight: FontWeight.w600, color: textColor),
              ),
              subtitle: Text(
                'Direct ticket dispatch to hospital & web dashboard',
                style: TextStyle(fontSize: 12, color: subtextColor),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                DeviceUtils.hapticLight();
                HelpSupportModal.show(context);
              },
            ),
          ),

          const SizedBox(height: 32),

          // Log Out Button
          SizedBox(
            width: double.infinity,
            height: 52,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.danger,
                side: const BorderSide(color: AppColors.danger, width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              onPressed: _confirmSignOut,
              icon: const Icon(Icons.logout_rounded),
              label: Text(
                'logout_btn'.tr,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Explicit "Sign out and remove data from this device" Button
          SizedBox(
            width: double.infinity,
            height: 48,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: AppColors.danger.withValues(alpha: 0.8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              onPressed: _confirmRemoveLocalData,
              icon: const Icon(Icons.delete_forever_rounded, size: 18),
              label: const Text(
                'Sign out and remove data from this device',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          _buildSyncIssuesSection(isDark),
          ValueListenableBuilder<bool>(
            valueListenable: ApiClient.isLiveNotifier,
            builder: (context, isLive, _) {
              return Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: isLive
                      ? AppColors.success.withValues(alpha: 0.12)
                      : AppColors.primaryBlue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isLive ? AppColors.success : AppColors.primaryBlue,
                    width: 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          isLive
                              ? Icons.cloud_done_rounded
                              : Icons.cloud_off_rounded,
                          color: isLive
                              ? AppColors.success
                              : AppColors.primaryBlue,
                          size: 26,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isLive
                                    ? 'Cloud Server Synchronized'
                                    : 'Local Device Storage (Offline)',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: isLive
                                      ? AppColors.success
                                      : AppColors.primaryBlue,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                isLive
                                    ? 'Connected to $_currentApiUrl'
                                    : 'Operating in secure offline mode ($_currentApiUrl)',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: subtextColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: _showApiConfigDialog,
                        icon: const Icon(
                          Icons.settings_ethernet_rounded,
                          size: 14,
                        ),
                        label: const Text(
                          'Configure Backend API',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  Widget _buildSyncIssuesSection(bool isDark) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        SyncQueueService.failedCountNotifier,
        SyncQueueService.pendingCountNotifier,
      ]),
      builder: (context, _) {
        final failed = SyncQueueService.failedCount;
        final pending = SyncQueueService.pendingCount;
        if (failed == 0 && pending == 0) {
          return const SizedBox.shrink();
        }

        final lastErr = SyncQueueService.lastErrorMessage ??
            (failed > 0
                ? 'Upload failed after 5 attempts.'
                : 'Pending upload to backend server.');

        return Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: failed > 0
                ? AppColors.danger.withValues(alpha: isDark ? 0.15 : 0.08)
                : AppColors.warning.withValues(alpha: isDark ? 0.15 : 0.08),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: failed > 0
                  ? AppColors.danger.withValues(alpha: 0.4)
                  : AppColors.warning.withValues(alpha: 0.4),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    failed > 0
                        ? Icons.sync_problem_rounded
                        : Icons.cloud_upload_outlined,
                    color: failed > 0 ? AppColors.danger : AppColors.warning,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      failed > 0
                          ? 'Sync issues ($failed failed, $pending pending)'
                          : 'Pending sync ($pending changes)',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color:
                            failed > 0 ? AppColors.danger : AppColors.warning,
                      ),
                    ),
                  ),
                  if (failed > 0)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryBlue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () async {
                        DeviceUtils.hapticLight();
                        await SyncQueueService.retryFailed();
                      },
                      icon: const Icon(Icons.refresh_rounded, size: 14),
                      label: const Text(
                        'Retry',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                lastErr,
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.grey.shade300 : Colors.grey.shade800,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSectionHeader(String title, Color textColor) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.bold,
        color: textColor.withValues(alpha: 0.8),
        letterSpacing: 0.5,
      ),
    );
  }
}
