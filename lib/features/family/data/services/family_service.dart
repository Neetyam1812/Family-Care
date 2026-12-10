import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:familycare/core/constants/sync_tables.dart';
import 'package:familycare/core/network/api_client.dart';
import 'package:familycare/core/network/api_endpoints.dart';
import 'package:familycare/core/utils/id_utils.dart';
import 'package:familycare/features/auth/data/models/user_model.dart';
import 'package:familycare/features/auth/data/services/auth_service.dart';
import 'package:familycare/features/family/data/models/family_member_model.dart';
import 'package:familycare/services/sync_queue_service.dart';

class FamilyService {
  static String get _keyFamilyMembers {
    final uid = AuthService.currentUser.id;
    return uid.isNotEmpty ? 'fc_family_members_v1_$uid' : 'fc_family_members_v1';
  }

  static String get _keySeeded {
    final uid = AuthService.currentUser.id;
    return uid.isNotEmpty ? 'fc_family_seeded_$uid' : 'fc_family_seeded_v1';
  }

  static final Map<String, String> migratedMemberIdMap = {};
  static final List<FamilyMemberModel> _members = [];
  static bool _initialized = false;
  static bool get isInitialized => _initialized;
  static String? lastError;

  static final ValueNotifier<List<FamilyMemberModel>> membersNotifier =
      ValueNotifier<List<FamilyMemberModel>>([]);

  static List<FamilyMemberModel> get currentMembers => List.unmodifiable(_members);

  static const List<Color> _palette = [
    Color(0xFF0D9488),
    Color(0xFF2563EB),
    Color(0xFF7C3AED),
    Color(0xFFEA580C),
    Color(0xFFDB2777),
    Color(0xFF059669),
  ];

  static List<String> uniqueMemberNames() {
    final seen = <String>{};
    final result = <String>[];
    for (final m in _members) {
      if (seen.add(m.name)) result.add(m.name);
    }
    return result;
  }

  static Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_keyFamilyMembers);

      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = jsonDecode(jsonStr) as List;
        _members
          ..clear()
          ..addAll(decoded.map((e) => FamilyMemberModel.fromJson(Map<String, dynamic>.from(e as Map))));
      } else {
        _members.clear();
        await prefs.setBool(_keySeeded, true);
      }

      _initialized = true;
      membersNotifier.value = List.from(_members);

      if (ApiClient.hasActiveEndpoint && AuthService.currentUser.id.isNotEmpty) {
        unawaited(fetchMembers());
      }
    } catch (e) {
      debugPrint('FamilyService init error: $e');
    }
  }

  static Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _keyFamilyMembers,
        jsonEncode(_members.map((m) => m.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('FamilyService persist error: $e');
    }
  }

  static void resetMemory() {
    _members.clear();
    _initialized = false;
    membersNotifier.value = [];
  }

  static Future<void> clearData({bool deleteStorage = true}) async {
    final prefs = await SharedPreferences.getInstance();
    if (deleteStorage) {
      await prefs.remove(_keyFamilyMembers);
      await prefs.remove(_keySeeded);
    }
    resetMemory();
  }

  static FamilyMemberModel _fromApiDto(Map<String, dynamic> dto, int idx, {FamilyMemberModel? existing}) {
    final id = dto['id']?.toString() ?? '';
    final allergiesRaw = dto['allergies']?.toString() ?? '';
    final allergies = allergiesRaw
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final relation = dto['relationship']?.toString() ?? 'Other';
    final condition = dto['chronicConditions']?.toString() ?? '';

    return FamilyMemberModel(
      id: id,
      name: dto['fullName']?.toString() ?? existing?.name ?? 'Member',
      relation: relation,
      age: (dto['age'] as num?)?.toInt() ?? existing?.age ?? 30,
      bloodType: dto['bloodType']?.toString() ?? 'Unknown',
      condition: condition.isNotEmpty ? condition : 'Healthy',
      allergies: allergies,
      caregiver: existing?.caregiver ??
          (AuthService.currentUser.name.isNotEmpty ? AuthService.currentUser.name : 'Family Admin'),
      status: existing?.status ?? 'Profile Active',
      metric: existing?.metric ?? 'Synced with Portal',
      color: existing?.color ?? _palette[idx % _palette.length],
      icon: existing?.icon ?? Icons.person_rounded,
      emergencyPhone: dto['emergencyPhone']?.toString() ?? existing?.emergencyPhone ?? '',
      email: dto['email']?.toString() ?? existing?.email,
      phone: dto['phone']?.toString() ?? existing?.phone,
      linkedUserId: dto['linkedUserId']?.toString() ?? existing?.linkedUserId,
      accessStatus: (dto['accessStatus']?.toString() ?? existing?.accessStatus ?? 'NONE').toUpperCase(),
      hasTrackerBand: existing?.hasTrackerBand ?? false,
      trackerBandModel: existing?.trackerBandModel,
      batteryLevel: existing?.batteryLevel ?? 88,
      lastSyncTime: existing?.lastSyncTime ?? 'Synced',
      stepsToday: existing?.stepsToday ?? 4820,
      stepGoal: existing?.stepGoal ?? 6000,
      sleepHours: existing?.sleepHours ?? '7h 20m',
      mood: existing?.mood ?? 'Calm & Good',
      waterCups: existing?.waterCups ?? 5,
      todaySymptoms: existing?.todaySymptoms ?? const [],
      mealsChecked: existing?.mealsChecked ?? const {'Breakfast': true, 'Lunch': true, 'Dinner': false},
    );
  }

  static Map<String, dynamic> _toApiPayload(FamilyMemberModel m) {
    final dob = DateTime.now().subtract(Duration(days: (m.age.clamp(1, 120)) * 365));
    final dobStr = '${dob.year.toString().padLeft(4, '0')}-'
        '${dob.month.toString().padLeft(2, '0')}-'
        '${dob.day.toString().padLeft(2, '0')}';
    final giveAccess = m.accessStatus == 'INVITED' || m.accessStatus == 'ACTIVE';
    return {
      'fullName': m.name.trim(),
      'relationship': m.relation.trim().isEmpty ? 'Other' : m.relation.trim(),
      'age': m.age,
      'dateOfBirth': dobStr,
      'bloodType': m.bloodType.trim().isEmpty ? 'Unknown' : m.bloodType.trim(),
      'allergies': m.allergies.join(', '),
      'chronicConditions': m.condition == 'Healthy' || m.condition == 'None' ? '' : m.condition,
      'emergencyPhone': m.emergencyPhone.trim(),
      if (m.email != null && m.email!.trim().isNotEmpty) 'email': m.email!.trim(),
      if (m.phone != null && m.phone!.trim().isNotEmpty) 'phone': m.phone!.trim(),
      'giveAccess': giveAccess,
    };
  }

  static final Map<String, String> _sessionInviteCodes = {};
  static String? getInviteCodeForMember(String memberId) => _sessionInviteCodes[memberId];

  static Future<List<FamilyMemberModel>> fetchMembers() async {
    try {
      final userId = AuthService.currentUser.id;
      if (ApiClient.hasActiveEndpoint && userId.isNotEmpty) {
        final token = await AuthService.getSessionToken();
        if (token != null && token.isNotEmpty) {
          final res = await ApiClient.requestDetailed(ApiEndpoints.familyMembers, token: token);
          if (res.isSuccess && res.data is Map && res.data['items'] is List) {
            final rawItems = res.data['items'] as List;
            final existingById = {for (final m in _members) m.id: m};
            final serverItems = <FamilyMemberModel>[];
            for (var i = 0; i < rawItems.length; i++) {
              final map = Map<String, dynamic>.from(rawItems[i] as Map);
              final id = map['id']?.toString() ?? '';
              serverItems.add(_fromApiDto(map, i, existing: existingById[id]));
            }

            final serverIds = serverItems.map((m) => m.id).toSet();
            final pendingLocalIds = SyncQueueService.pendingRecordIdsForTable(SyncTables.familyMembers);
            for (final local in _members) {
              if (!serverIds.contains(local.id) && pendingLocalIds.contains(local.id)) {
                serverItems.add(local);
              }
            }

            _members
              ..clear()
              ..addAll(serverItems);
            await _persist();
            membersNotifier.value = List.from(_members);
            lastError = null;
          }
        }
      }
    } catch (e) {
      debugPrint('FamilyService: fetchMembers error (keeping local cache): $e');
    }
    return List.from(_members);
  }

  static Future<bool> addMember(FamilyMemberModel newMember) async {
    final cleanName = newMember.name.trim();
    if (cleanName.isEmpty) return false;
    final duplicate = _members.any((m) => m.name.trim().toLowerCase() == cleanName.toLowerCase());
    if (duplicate) return false;

    final normalizedId = IdUtils.ensureId(newMember.id);
    final memberWithId = newMember.copyWith(id: normalizedId);
    final payload = _toApiPayload(memberWithId);

    _members.add(memberWithId);
    membersNotifier.value = List.from(_members);
    await _persist();

    if (ApiClient.hasActiveEndpoint) {
      final token = await AuthService.getSessionToken();
      if (token != null && token.isNotEmpty) {
        final res = await ApiClient.requestDetailed(
          ApiEndpoints.familyMembers,
          method: 'POST',
          body: payload,
          token: token,
        );
        if (res.isSuccess && res.data is Map) {
          final map = Map<String, dynamic>.from(res.data as Map);
          final serverMember = _fromApiDto(
            map,
            _members.length - 1,
            existing: memberWithId,
          );
          if (map['inviteCode'] != null && map['inviteCode'].toString().isNotEmpty) {
            _sessionInviteCodes[serverMember.id] = map['inviteCode'].toString();
          }
          final idx = _members.indexWhere((m) => m.id == normalizedId);
          if (idx != -1) _members[idx] = serverMember;
          migratedMemberIdMap[normalizedId] = serverMember.id;
          membersNotifier.value = List.from(_members);
          await _persist();
          SyncQueueService.lastOperationQueuedOffline = false;
          lastError = null;
          return true;
        }
        if (!res.isNetworkError) {
          _members.removeWhere((m) => m.id == normalizedId);
          membersNotifier.value = List.from(_members);
          await _persist();
          lastError = res.errorMessage;
          return false;
        }
      }
    }

    await SyncQueueService.enqueue(
      table: SyncTables.familyMembers,
      action: 'upsert',
      recordId: normalizedId,
      payload: payload,
    );
    return true;
  }

  static bool canUserManageMember(FamilyMemberModel member, [UserModel? user]) {
    final current = user ?? AuthService.currentUser;
    if (current.canManageFamily) return true;
    final cg = member.caregiver.trim().toLowerCase();
    final uname = current.name.trim().toLowerCase();
    if (uname.isNotEmpty && cg.contains(uname)) return true;
    return false;
  }

  static Future<bool> removeMember(String id, {UserModel? performingUser}) async {
    final index = _members.indexWhere((m) => m.id == id);
    if (index == -1) return false;
    if (!canUserManageMember(_members[index], performingUser)) return false;

    final removed = _members[index];
    if (ApiClient.hasActiveEndpoint && IdUtils.isServerId(id)) {
      final token = await AuthService.getSessionToken();
      if (token != null && token.isNotEmpty) {
        final res = await ApiClient.requestDetailed(
          ApiEndpoints.familyMemberById(id),
          method: 'DELETE',
          token: token,
        );
        if (!res.isSuccess && !res.isNetworkError && res.statusCode != 404) {
          lastError = res.errorMessage;
          return false;
        }
        if (res.isNetworkError) {
          await SyncQueueService.enqueue(
            table: SyncTables.familyMembers,
            action: 'delete',
            recordId: id,
            payload: {'id': id},
          );
        } else {
          SyncQueueService.lastOperationQueuedOffline = false;
        }
      } else {
        await SyncQueueService.enqueue(
          table: SyncTables.familyMembers,
          action: 'delete',
          recordId: id,
          payload: {'id': id},
        );
      }
    } else if (IdUtils.isServerId(id)) {
      await SyncQueueService.enqueue(
        table: SyncTables.familyMembers,
        action: 'delete',
        recordId: id,
        payload: {'id': id},
      );
    }

    _members.removeWhere((m) => m.id == removed.id);
    membersNotifier.value = List.from(_members);
    await _persist();
    return true;
  }

  static Future<bool> updateMember(
    FamilyMemberModel updatedMember, {
    UserModel? performingUser,
  }) async {
    final index = _members.indexWhere((m) => m.id == updatedMember.id);
    if (index == -1) return false;
    if (!canUserManageMember(_members[index], performingUser)) return false;

    final targetId = updatedMember.id;
    final payload = _toApiPayload(updatedMember);

    if (ApiClient.hasActiveEndpoint && IdUtils.isServerId(targetId)) {
      final token = await AuthService.getSessionToken();
      if (token != null && token.isNotEmpty) {
        final res = await ApiClient.requestDetailed(
          ApiEndpoints.familyMemberById(targetId),
          method: 'PUT',
          body: payload,
          token: token,
        );
        if (res.isSuccess && res.data is Map) {
          final map = Map<String, dynamic>.from(res.data as Map);
          _members[index] = _fromApiDto(
            map,
            index,
            existing: updatedMember,
          );
          if (map['inviteCode'] != null && map['inviteCode'].toString().isNotEmpty) {
            _sessionInviteCodes[targetId] = map['inviteCode'].toString();
          }
          membersNotifier.value = List.from(_members);
          await _persist();
          SyncQueueService.lastOperationQueuedOffline = false;
          return true;
        }
        if (!res.isNetworkError) {
          lastError = res.errorMessage;
          return false;
        }
      }
    }

    _members[index] = updatedMember;
    membersNotifier.value = List.from(_members);
    await _persist();
    await SyncQueueService.enqueue(
      table: SyncTables.familyMembers,
      action: 'upsert',
      recordId: targetId,
      payload: payload,
    );
    return true;
  }

  static Future<String?> resendInvite(String memberId) async {
    try {
      if (!ApiClient.hasActiveEndpoint || !IdUtils.isServerId(memberId)) return null;
      final token = await AuthService.getSessionToken();
      if (token == null || token.isEmpty) return null;
      final res = await ApiClient.requestDetailed(
        ApiEndpoints.familyMemberResendInvite(memberId),
        method: 'POST',
        token: token,
      );
      if (res.isSuccess && res.data is Map) {
        final map = Map<String, dynamic>.from(res.data as Map);
        final idx = _members.indexWhere((m) => m.id == memberId);
        if (idx != -1) {
          _members[idx] = _fromApiDto(map, idx, existing: _members[idx]);
          membersNotifier.value = List.from(_members);
          await _persist();
        }
        final code = map['inviteCode']?.toString();
        if (code != null && code.isNotEmpty) {
          _sessionInviteCodes[memberId] = code;
        }
        return code;
      }
      lastError = res.errorMessage;
    } catch (e) {
      debugPrint('FamilyService.resendInvite error: $e');
    }
    return null;
  }

  static Future<bool> removeAppAccess(String memberId) async {
    try {
      _sessionInviteCodes.remove(memberId);
      if (!ApiClient.hasActiveEndpoint || !IdUtils.isServerId(memberId)) return false;
      final token = await AuthService.getSessionToken();
      if (token == null || token.isEmpty) return false;
      final res = await ApiClient.requestDetailed(
        ApiEndpoints.familyMemberAccess(memberId),
        method: 'DELETE',
        token: token,
      );
      if (res.isSuccess && res.data is Map) {
        final idx = _members.indexWhere((m) => m.id == memberId);
        if (idx != -1) {
          _members[idx] = _fromApiDto(
            Map<String, dynamic>.from(res.data as Map),
            idx,
            existing: _members[idx],
          ).copyWith(accessStatus: 'NONE');
          membersNotifier.value = List.from(_members);
          await _persist();
        }
        return true;
      }
      lastError = res.errorMessage;
    } catch (e) {
      debugPrint('FamilyService.removeAppAccess error: $e');
    }
    return false;
  }

  static Future<bool> assignCaregiver(String memberId, String caregiverName) async {
    final index = _members.indexWhere((m) => m.id == memberId);
    if (index == -1) return false;
    _members[index] = _members[index].copyWith(caregiver: caregiverName);
    membersNotifier.value = List.from(_members);
    await _persist();
    return true;
  }

  static FamilyMemberModel? getMemberById(String id) {
    try {
      return _members.firstWhere((m) => m.id == id);
    } catch (_) {
      return null;
    }
  }

  static FamilyMemberModel? getMemberByName(String name) {
    final clean = name.trim().toLowerCase();
    try {
      return _members.firstWhere((m) => m.name.trim().toLowerCase() == clean);
    } catch (_) {
      return null;
    }
  }

  static bool updateWellness(
    String memberId, {
    String? mood,
    int? waterCups,
    List<String>? symptoms,
    Map<String, bool>? meals,
  }) {
    final index = _members.indexWhere((m) => m.id == memberId);
    if (index == -1) return false;
    _members[index] = _members[index].copyWith(
      mood: mood,
      waterCups: waterCups,
      todaySymptoms: symptoms,
      mealsChecked: meals,
    );
    membersNotifier.value = List.from(_members);
    unawaited(_persist());
    return true;
  }

  static bool toggleTrackerBand(String memberId, bool enabled, {String? model}) {
    final index = _members.indexWhere((m) => m.id == memberId);
    if (index == -1) return false;
    _members[index] = _members[index].copyWith(
      hasTrackerBand: enabled,
      trackerBandModel: model,
    );
    membersNotifier.value = List.from(_members);
    unawaited(_persist());
    return true;
  }

  static bool resyncTrackerBand(String memberId) {
    final index = _members.indexWhere((m) => m.id == memberId);
    if (index == -1 || !_members[index].hasTrackerBand) return false;
    _members[index] = _members[index].copyWith(lastSyncTime: 'Just now');
    membersNotifier.value = List.from(_members);
    unawaited(_persist());
    return true;
  }
}
