import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:familycare/core/constants/app_colors.dart';
import 'package:familycare/core/utils/device_utils.dart';
import 'package:familycare/models/family_member_model.dart';
import 'package:familycare/models/user_model.dart';
import 'package:familycare/screens/member_detail_screen.dart';
import 'package:familycare/services/auth_service.dart';
import 'package:familycare/services/family_service.dart';
import 'package:familycare/widgets/status_chip.dart';
import 'package:familycare/widgets/family_chat_modal.dart';
import 'package:familycare/features/family/presentation/widgets/edit_member_dialog.dart';
import 'package:familycare/services/language_service.dart';
import 'package:familycare/services/sync_queue_service.dart';
import 'package:familycare/core/utils/id_utils.dart';

class FamilyTab extends StatefulWidget {
  const FamilyTab({super.key});

  @override
  State<FamilyTab> createState() => _FamilyTabState();
}

class _FamilyTabState extends State<FamilyTab> {
  void _openFamilyChat(BuildContext context, [String? targetMember]) {
    FamilyChatModal.show(context, targetMember: targetMember);
  }

  void _showAddMemberDialog() {
    showDialog(
      context: context,
      builder: (ctx) => const _AddMemberDialog(),
    );
  }

  void _showEditMemberDialog(FamilyMemberModel member) {
    EditMemberDialog.show(context, member);
  }

  void _showRemoveMemberDialog(FamilyMemberModel member) {
    DeviceUtils.hapticLight();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dialogBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final textColor = isDark ? AppColors.textLight : AppColors.textDark;
    final subtextColor =
        isDark ? AppColors.textMutedDark : AppColors.textMutedLight;
    final borderColor =
        isDark ? const Color(0xFF1E293B) : AppColors.lightBorder;

    bool isProcessing = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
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
                  color: AppColors.danger.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.person_remove_rounded,
                  color: AppColors.danger,
                  size: 22,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Remove Family Member?',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          content: Text(
            'Are you sure you want to remove ${member.name} from your Family Circle? This action may affect access to shared family information.',
            style: TextStyle(
              fontSize: 14,
              color: subtextColor,
              height: 1.4,
            ),
          ),
          actions: [
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: subtextColor,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              ),
              onPressed: isProcessing ? null : () => Navigator.pop(dialogCtx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.danger,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: isProcessing
                  ? null
                  : () async {
                      setDialogState(() => isProcessing = true);
                      final messenger = ScaffoldMessenger.of(context);
                      final nav = Navigator.of(dialogCtx);

                      final success =
                          await FamilyService.removeMember(member.id);
                      if (mounted) {
                        if (success) {
                          nav.pop();
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                '${member.name} removed from Family Circle',
                              ),
                              backgroundColor: AppColors.secondaryTeal,
                            ),
                          );
                        } else {
                          setDialogState(() => isProcessing = false);
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Failed to remove member. You may not have permission to manage this family group.',
                              ),
                              backgroundColor: AppColors.danger,
                            ),
                          );
                        }
                      }
                    },
              child: isProcessing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      'Remove Member',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _showAssignCaregiverDialog(FamilyMemberModel member) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dialogBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final textColor = isDark ? AppColors.textLight : AppColors.textDark;
    final subtextColor =
        isDark ? AppColors.textMutedDark : AppColors.textMutedLight;
    final inputBg = isDark ? const Color(0xFF0F172A) : AppColors.lightCardSubtle;
    final borderColor =
        isDark ? const Color(0xFF1E293B) : AppColors.lightBorder;

    final defaultCaregiver = AuthService.currentUser.name.isNotEmpty
        ? '${AuthService.currentUser.name} (Admin)'
        : 'Family Admin';
    String selectedCaregiver = defaultCaregiver;

    final caregiverOptions = <String>{
      defaultCaregiver,
      'Arthur Johnson (Co-Admin)',
      'Visiting Nurse Practitioner',
      'Designated Family Guardian',
    }.toList();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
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
                color: AppColors.primaryBlue.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.assignment_ind_rounded,
                color: AppColors.primaryBlue,
                size: 22,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Assign Caregiver',
                style: TextStyle(
                  fontSize: 18,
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
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Member: ',
                      style: TextStyle(fontSize: 13, color: subtextColor),
                    ),
                    Expanded(
                      child: Text(
                        member.name,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: AppColors.secondaryTeal,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Select a verified family caregiver to manage medication adherence and doctor notifications for this profile.',
                  style: TextStyle(fontSize: 12, color: subtextColor),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  dropdownColor: dialogBg,
                  style: TextStyle(color: textColor, fontSize: 14),
                  initialValue: caregiverOptions.contains(selectedCaregiver)
                      ? selectedCaregiver
                      : defaultCaregiver,
                  items: caregiverOptions
                      .map(
                        (c) => DropdownMenuItem(
                          value: c,
                          child: Text(
                            c,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: TextStyle(color: textColor),
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (val) =>
                      selectedCaregiver = val ?? selectedCaregiver,
                  decoration: InputDecoration(
                    labelText: 'Assigned Caregiver',
                    labelStyle: TextStyle(fontSize: 13, color: subtextColor),
                    filled: true,
                    fillColor: inputBg,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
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
                      borderSide: const BorderSide(
                        color: AppColors.primaryBlue,
                        width: 1.5,
                      ),
                    ),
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
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            ),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryBlue,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              final nav = Navigator.of(ctx);
              await FamilyService.assignCaregiver(member.id, selectedCaregiver);
              if (mounted) {
                nav.pop();
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(
                      '$selectedCaregiver assigned to ${member.name}',
                    ),
                  ),
                );
              }
            },
            child: const Text(
              'Confirm',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  void _showCallingOptionsModal(
    BuildContext context,
    FamilyMemberModel member,
  ) {
    DeviceUtils.hapticLight();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => Material(
        color: isDark ? AppColors.darkCard : AppColors.lightCard,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: member.color.withValues(alpha: 0.15),
                  child: Icon(member.icon, color: member.color, size: 26),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Call ${member.name}',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : AppColors.textDark,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        'Emergency Phone: ${member.emergencyPhone}',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white60 : Colors.grey,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Option 1: Direct Phone Call
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.primaryBlue.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.call_rounded,
                  color: AppColors.primaryBlue,
                ),
              ),
              title: Text(
                'direct_phone_call'.tr,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              subtitle: Text(
                'Dial native phone line: ${member.emergencyPhone}',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
              trailing: const Icon(
                Icons.arrow_forward_ios_rounded,
                size: 14,
                color: Colors.grey,
              ),
              onTap: () {
                Navigator.pop(sheetCtx);
                DeviceUtils.makePhoneCall(context, member.emergencyPhone);
              },
            ),

            const Divider(height: 16),

            // Option 2: In-App Family Messenger
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.secondaryTeal.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.forum_rounded,
                  color: AppColors.secondaryTeal,
                ),
              ),
              title: Text(
                'in_app_chat'.tr,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              subtitle: const Text(
                'Send instant private message inside FamilyCare',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              trailing: const Icon(
                Icons.arrow_forward_ios_rounded,
                size: 14,
                color: Colors.grey,
              ),
              onTap: () {
                Navigator.pop(sheetCtx);
                _openFamilyChat(context, member.name);
              },
            ),

            const SizedBox(height: 12),
          ],
        ),
      ),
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
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Row
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'family_circle'.tr,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: textColor,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      ValueListenableBuilder<List<FamilyMemberModel>>(
                        valueListenable: FamilyService.membersNotifier,
                        builder: (context, members, _) {
                          return Text(
                            '${members.length} Active Profiles Connected',
                            style: TextStyle(fontSize: 13, color: subtextColor),
                            overflow: TextOverflow.ellipsis,
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (AuthService.currentUser.id.isEmpty ||
                    AuthService.currentUser.canManageFamily)
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.secondaryTeal,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    onPressed: _showAddMemberDialog,
                    icon: const Icon(Icons.person_add_rounded, size: 18),
                    label: Text(
                      'add_member'.tr,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ),
              ],
            ),

            const SizedBox(height: 18),

            // In-App Family Group Chat Banner
            GestureDetector(
              onTap: () => _openFamilyChat(context),
              child: Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF1E293B)
                        : AppColors.lightBorder,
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
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppColors.primaryBlue.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.forum_rounded,
                        color: AppColors.primaryBlue,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  'group_chat'.tr,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                    color: textColor,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                width: 7,
                                height: 7,
                                decoration: const BoxDecoration(
                                  color: AppColors.success,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'chat_subtitle'.tr,
                            style: TextStyle(fontSize: 12, color: subtextColor),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryBlue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () => _openFamilyChat(context),
                      child: Text(
                        'chat_btn'.tr,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Family Member List
            ValueListenableBuilder<UserModel>(
              valueListenable: AuthService.currentUserNotifier,
              builder: (context, currentUser, _) {
                return ValueListenableBuilder<List<FamilyMemberModel>>(
                  valueListenable: FamilyService.membersNotifier,
                  builder: (context, members, _) {
                    return ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: members.length,
                      itemBuilder: (context, index) {
                        final member = members[index];
                        final bool canManage =
                            FamilyService.canUserManageMember(
                              member,
                              currentUser,
                            );
                        return GestureDetector(
                          onTap: () {
                            DeviceUtils.hapticLight();
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) =>
                                    MemberDetailScreen(member: member),
                              ),
                            );
                          },
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 14),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: cardColor,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: isDark
                                    ? const Color(0xFF1E293B)
                                    : AppColors.lightBorder,
                                width: 1.0,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha: isDark ? 0.2 : 0.03,
                                  ),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    CircleAvatar(
                                      radius: 24,
                                      backgroundColor: member.color.withValues(
                                        alpha: 0.15,
                                      ),
                                      child: Icon(
                                        member.icon,
                                        color: member.color,
                                        size: 26,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              Text(
                                                member.name,
                                                style: TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 16,
                                                  color: textColor,
                                                ),
                                                maxLines: 1,
                                                overflow:
                                                    TextOverflow.ellipsis,
                                              ),
                                              StatusChip(
                                                label:
                                                    member.bloodType.isNotEmpty
                                                    ? member.bloodType
                                                    : 'Not set',
                                                color: AppColors.danger,
                                                isFilled: true,
                                                fontSize: 11,
                                              ),
                                              if (member.accessStatus == 'INVITED')
                                                const StatusChip(
                                                  label: 'Invited',
                                                  color: AppColors.warning,
                                                  fontSize: 10,
                                                )
                                              else if (member.accessStatus == 'ACTIVE')
                                                const StatusChip(
                                                  label: 'App active',
                                                  color: AppColors.success,
                                                  fontSize: 10,
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            '${member.relation} • Age ${member.age} • ${member.condition}',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: subtextColor,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          style: IconButton.styleFrom(
                                            minimumSize: const Size(28, 28),
                                            padding: const EdgeInsets.all(4),
                                            tapTargetSize:
                                                MaterialTapTargetSize.shrinkWrap,
                                          ),
                                          icon: const Icon(
                                            Icons.chat_bubble_rounded,
                                            color: AppColors.primaryBlue,
                                            size: 19,
                                          ),
                                          tooltip: 'Family In-App Chat',
                                          onPressed: () =>
                                              _openFamilyChat(context, member.name),
                                        ),
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          style: IconButton.styleFrom(
                                            minimumSize: const Size(28, 28),
                                            padding: const EdgeInsets.all(4),
                                            tapTargetSize:
                                                MaterialTapTargetSize.shrinkWrap,
                                          ),
                                          icon: const Icon(
                                            Icons.phone_in_talk_rounded,
                                            color: AppColors.secondaryTeal,
                                            size: 19,
                                          ),
                                          tooltip: 'Call & Connect',
                                          onPressed: () =>
                                              _showCallingOptionsModal(
                                                context,
                                                member,
                                              ),
                                        ),
                                        if (canManage) ...[
                                          IconButton(
                                            visualDensity: VisualDensity.compact,
                                            style: IconButton.styleFrom(
                                              minimumSize: const Size(28, 28),
                                              padding: const EdgeInsets.all(4),
                                              tapTargetSize:
                                                  MaterialTapTargetSize.shrinkWrap,
                                            ),
                                            icon: const Icon(
                                              Icons.edit_outlined,
                                              color: AppColors.primaryBlue,
                                              size: 19,
                                            ),
                                            tooltip: 'Edit Member',
                                            onPressed: () =>
                                                _showEditMemberDialog(member),
                                          ),
                                          IconButton(
                                            visualDensity: VisualDensity.compact,
                                            style: IconButton.styleFrom(
                                              minimumSize: const Size(28, 28),
                                              padding: const EdgeInsets.all(4),
                                              tapTargetSize:
                                                  MaterialTapTargetSize.shrinkWrap,
                                            ),
                                            icon: const Icon(
                                              Icons.delete_outline_rounded,
                                              color: AppColors.danger,
                                              size: 19,
                                            ),
                                            tooltip: 'Remove Member',
                                            onPressed: () =>
                                                _showRemoveMemberDialog(member),
                                          ),
                                          if (currentUser.canManageFamily &&
                                              member.accessStatus != 'NONE')
                                            PopupMenuButton<String>(
                                              padding: EdgeInsets.zero,
                                              icon: const Icon(
                                                Icons.more_vert_rounded,
                                                size: 18,
                                              ),
                                              onSelected: (val) async {
                                                if (val == 'resend') {
                                                  final code =
                                                      await FamilyService.resendInvite(
                                                        member.id,
                                                      );
                                                  if (!context.mounted) return;
                                                  ScaffoldMessenger.of(
                                                    context,
                                                  ).showSnackBar(
                                                    SnackBar(
                                                      content: Text(
                                                        code != null
                                                            ? 'Invite resent! Code: $code'
                                                            : 'Could not resend invite.',
                                                      ),
                                                    ),
                                                  );
                                                } else if (val == 'show_code') {
                                                  final code =
                                                      FamilyService.getInviteCodeForMember(
                                                        member.id,
                                                      );
                                                  if (!context.mounted) return;
                                                  showDialog(
                                                    context: context,
                                                    builder: (c) => AlertDialog(
                                                      title: const Text('Invite Code'),
                                                      content: Text(
                                                        code != null
                                                            ? 'Share this 6-digit code with ${member.name}:\n\n$code'
                                                            : 'Tap "Resend invite" to generate a fresh 6-digit invite code.',
                                                      ),
                                                      actions: [
                                                        TextButton(
                                                          onPressed: () =>
                                                              Navigator.pop(c),
                                                          child: const Text('OK'),
                                                        ),
                                                      ],
                                                    ),
                                                  );
                                                } else if (val == 'remove_access') {
                                                  final ok =
                                                      await FamilyService.removeAppAccess(
                                                        member.id,
                                                      );
                                                  if (!context.mounted) return;
                                                  ScaffoldMessenger.of(
                                                    context,
                                                  ).showSnackBar(
                                                    SnackBar(
                                                      content: Text(
                                                        ok
                                                            ? 'App access removed for ${member.name}'
                                                            : 'Failed to remove app access.',
                                                      ),
                                                    ),
                                                  );
                                                }
                                              },
                                              itemBuilder: (ctx) => const [
                                                PopupMenuItem(
                                                  value: 'resend',
                                                  child: Text('Resend invite'),
                                                ),
                                                PopupMenuItem(
                                                  value: 'show_code',
                                                  child: Text('Show invite code'),
                                                ),
                                                PopupMenuItem(
                                                  value: 'remove_access',
                                                  child: Text('Remove app access'),
                                                ),
                                              ],
                                            ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF0F172A)
                                        : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isDark
                                          ? const Color(0xFF1E293B)
                                          : const Color(0xFFE2E8F0),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.shield_outlined,
                                        size: 14,
                                        color: AppColors.secondaryTeal,
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text.rich(
                                          TextSpan(
                                            text: 'Caregiver: ',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: subtextColor,
                                            ),
                                            children: [
                                              TextSpan(
                                                text: member.caregiver,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w600,
                                                  color:
                                                      AppColors.secondaryTeal,
                                                ),
                                              ),
                                            ],
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      InkWell(
                                        onTap: () =>
                                            _showAssignCaregiverDialog(member),
                                        borderRadius: BorderRadius.circular(6),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          child: Text(
                                            'assign'.tr,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: AppColors.primaryBlue,
                                              fontWeight: FontWeight.bold,
                                              decoration:
                                                  TextDecoration.underline,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                );
              },
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}

class _AddMemberDialog extends StatefulWidget {
  const _AddMemberDialog();

  @override
  State<_AddMemberDialog> createState() => _AddMemberDialogState();
}

class _AddMemberDialogState extends State<_AddMemberDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _ageCtrl;
  late final TextEditingController _allergyCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _accessPhoneCtrl;

  String _bloodGroup = 'O+';
  String _relation = 'Parent';
  bool _giveAppAccess = false;
  String? _nameError;
  String? _phoneError;
  String? _ageError;
  String? _accessError;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController();
    _phoneCtrl = TextEditingController();
    _ageCtrl = TextEditingController();
    _allergyCtrl = TextEditingController();
    _emailCtrl = TextEditingController();
    _accessPhoneCtrl = TextEditingController();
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
          const Icon(
            Icons.person_add_rounded,
            color: AppColors.secondaryTeal,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'add_member'.tr,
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
                      initialValue: [
                        'A+',
                        'A-',
                        'B+',
                        'B-',
                        'O+',
                        'O-',
                        'AB+',
                        'AB-',
                      ].contains(_bloodGroup)
                          ? _bloodGroup
                          : 'O+',
                      items: ['A+', 'A-', 'B+', 'B-', 'O+', 'O-', 'AB+', 'AB-']
                          .map(
                            (bg) => DropdownMenuItem(
                              value: bg,
                              child: Text(bg, overflow: TextOverflow.ellipsis),
                            ),
                          )
                          .toList(),
                      onChanged: (val) => _bloodGroup = val ?? 'O+',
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
                initialValue: [
                  'Parent',
                  'Grandparent',
                  'Spouse',
                  'Child',
                  'Sibling',
                  'Other',
                ].contains(_relation)
                    ? _relation
                    : 'Parent',
                items: [
                  'Parent',
                  'Grandparent',
                  'Spouse',
                  'Child',
                  'Sibling',
                  'Other',
                ]
                    .map(
                      (r) => DropdownMenuItem(
                        value: r,
                        child: Text(r, overflow: TextOverflow.ellipsis),
                      ),
                    )
                    .toList(),
                onChanged: (val) => _relation = val ?? 'Parent',
                decoration: const InputDecoration(
                  labelText: 'Family Relationship',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _allergyCtrl,
                decoration: const InputDecoration(
                  labelText: 'Known Allergies (comma-separated)',
                  hintText: 'e.g. Penicillin, Peanuts',
                  prefixIcon: Icon(Icons.warning_amber_rounded),
                ),
              ),
              const SizedBox(height: 10),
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
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: subtextColor),
          onPressed: _isSaving ? null : () => Navigator.pop(context),
          child: Text('cancel'.tr),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.secondaryTeal,
            foregroundColor: Colors.white,
          ),
          onPressed: _isSaving
              ? null
              : () async {
                  final cleanName = _nameCtrl.text.trim();
                  final cleanPhone = _phoneCtrl.text.trim();
                  final cleanAge = _ageCtrl.text.trim();

                  bool hasError = false;
                  if (cleanName.isEmpty) {
                    _nameError = 'Full name is required';
                    hasError = true;
                  }
                  if (cleanPhone.isEmpty) {
                    _phoneError = 'Contact number is required';
                    hasError = true;
                  } else if (!FamilyMemberModel.isValidPhone(cleanPhone)) {
                    _phoneError =
                        'Enter a valid phone number (e.g. +91 98765 43210)';
                    hasError = true;
                  }
                  if (cleanAge.isNotEmpty) {
                    final ageVal = int.tryParse(cleanAge);
                    if (ageVal == null || ageVal < 0 || ageVal > 130) {
                      _ageError = 'Enter a valid age';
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

                  final memberName = cleanName;
                  final messenger = ScaffoldMessenger.of(context);
                  final nav = Navigator.of(context);
                  final success = await FamilyService.addMember(
                    FamilyMemberModel(
                      id: IdUtils.newUuid(),
                      name: memberName,
                      relation: _relation,
                      age: int.tryParse(cleanAge) ?? 30,
                      bloodType: _bloodGroup,
                      condition: 'Under Evaluation',
                      allergies: allergies,
                      caregiver: AuthService.currentUser.name.isNotEmpty
                          ? '${AuthService.currentUser.name} (Admin)'
                          : 'Family Admin',
                      status: 'Profile Active',
                      metric: 'Telemetry Syncing',
                      color: AppColors.secondaryTeal,
                      icon: Icons.person_rounded,
                      emergencyPhone: cleanPhone,
                      email: cleanAccessEmail.isNotEmpty ? cleanAccessEmail : null,
                      phone: cleanAccessPhone.isNotEmpty ? cleanAccessPhone : null,
                      accessStatus: _giveAppAccess ? 'INVITED' : 'NONE',
                    ),
                  );
                  if (mounted) {
                    if (success) {
                      nav.pop();
                      final msg = SyncQueueService.lastOperationQueuedOffline
                          ? 'Saved on this device. Will upload when possible.'
                          : '$memberName added to Family Circle';
                      messenger.showSnackBar(
                        SnackBar(content: Text(msg)),
                      );
                    } else {
                      setState(() => _isSaving = false);
                      messenger.showSnackBar(
                        const SnackBar(
                          content: Text('Could not save. Please try again.'),
                        ),
                      );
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
              : const Text('Add Member'),
        ),
      ],
    );
  }
}
