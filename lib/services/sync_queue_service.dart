import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:familycare/core/constants/sync_tables.dart';
import 'package:familycare/core/network/api_client.dart';
import 'package:familycare/core/network/api_endpoints.dart';
import 'package:familycare/core/utils/id_utils.dart';
import 'package:familycare/features/appointments/data/services/appointment_service.dart';
import 'package:familycare/features/auth/data/services/auth_service.dart';
import 'package:familycare/features/family/data/services/family_chat_service.dart';
import 'package:familycare/features/family/data/services/family_service.dart';
import 'package:familycare/features/medicines/data/services/medicine_service.dart';
import 'package:familycare/features/records/data/services/record_service.dart';
import 'package:familycare/features/support/data/services/support_ticket_service.dart';
import 'package:familycare/features/vitals/data/services/vitals_service.dart';

class PendingSyncItem {
  final String id;
  final String userId;
  final String table;
  final String action; // 'upsert' | 'delete'
  final Map<String, dynamic> payload;
  final String? recordId;
  final DateTime createdAt;
  int retryCount;
  String? lastError;

  PendingSyncItem({
    required this.id,
    required this.userId,
    required this.table,
    this.action = 'upsert',
    required this.payload,
    this.recordId,
    required this.createdAt,
    this.retryCount = 0,
    this.lastError,
  });

  String get endpoint {
    switch (table) {
      case SyncTables.familyMembers:
        return ApiEndpoints.familyMembers;
      case SyncTables.medicines:
        return ApiEndpoints.medicines;
      case SyncTables.medicineDoseLogs:
        return ApiEndpoints.medicineDoseLogs(recordId ?? '');
      case SyncTables.appointments:
        return ApiEndpoints.appointments;
      case SyncTables.healthRecords:
        return ApiEndpoints.records;
      case SyncTables.vitals:
        return ApiEndpoints.vitals;
      case SyncTables.activityLogs:
        return ApiEndpoints.activities;
      case SyncTables.supportTickets:
        return ApiEndpoints.supportTickets;
      case SyncTables.familyChat:
        return ApiEndpoints.chatMessages;
      case SyncTables.emergencyEvents:
        return ApiEndpoints.emergencySos;
      case SyncTables.emergencyContacts:
        return ApiEndpoints.emergencyContacts;
      default:
        return table;
    }
  }

  String get method => action == 'delete' ? 'DELETE' : 'POST';
  Map<String, dynamic> get body => payload;

  Map<String, dynamic> toJson() => {
        'id': id,
        'userId': userId,
        'table': table,
        'action': action,
        'payload': payload,
        'recordId': recordId,
        'createdAt': createdAt.toIso8601String(),
        'retryCount': retryCount,
        'lastError': lastError,
      };

  factory PendingSyncItem.fromJson(Map<String, dynamic> json) {
    final table = json['table']?.toString() ??
        SyncQueueService._tableFromEndpoint(json['endpoint']?.toString() ?? '') ??
        SyncTables.familyMembers;
    final action = json['action']?.toString() ??
        (json['method']?.toString().toUpperCase() == 'DELETE' ? 'delete' : 'upsert');
    final rawPayload = json['payload'] ?? json['body'];
    final payloadMap = rawPayload is Map
        ? Map<String, dynamic>.from(rawPayload)
        : <String, dynamic>{};

    return PendingSyncItem(
      id: json['id']?.toString() ?? IdUtils.newUuid(),
      userId: json['userId']?.toString() ?? '',
      table: table,
      action: action,
      payload: payloadMap,
      recordId: json['recordId']?.toString() ?? payloadMap['id']?.toString(),
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ?? DateTime.now(),
      retryCount: (json['retryCount'] as num?)?.toInt() ?? 0,
      lastError: json['lastError']?.toString(),
    );
  }
}

class SyncQueueService {
  static String? _tableFromEndpoint(String endpoint) {
    if (endpoint.contains('family-members')) return SyncTables.familyMembers;
    if (endpoint.contains('medicines')) return SyncTables.medicines;
    if (endpoint.contains('appointments')) return SyncTables.appointments;
    if (endpoint.contains('records')) return SyncTables.healthRecords;
    if (endpoint.contains('vitals')) return SyncTables.vitals;
    if (endpoint.contains('activities')) return SyncTables.activityLogs;
    if (endpoint.contains('support/tickets')) return SyncTables.supportTickets;
    if (endpoint.contains('chat/messages')) return SyncTables.familyChat;
    if (endpoint.contains('emergency/sos')) return SyncTables.emergencyEvents;
    if (endpoint.contains('emergency/contacts')) return SyncTables.emergencyContacts;
    return null;
  }

  static String get _keyQueue {
    final uid = AuthService.currentUser.id;
    return uid.isNotEmpty ? 'fc_pending_sync_queue_$uid' : 'fc_pending_sync_queue';
  }

  static String get _keyFailedQueue {
    final uid = AuthService.currentUser.id;
    return uid.isNotEmpty ? 'fc_failed_sync_queue_$uid' : 'fc_failed_sync_queue';
  }

  static final List<PendingSyncItem> _queue = [];
  static final List<PendingSyncItem> _failedQueue = [];

  static final ValueNotifier<int> pendingCountNotifier = ValueNotifier<int>(0);
  static final ValueNotifier<int> failedCountNotifier = ValueNotifier<int>(0);

  static bool lastOperationQueuedOffline = false;
  static int get pendingCount => _queue.length;
  static int get failedCount => _failedQueue.length;
  static List<PendingSyncItem> get pendingItems => List.unmodifiable(_queue);
  static List<PendingSyncItem> get failedItems => List.unmodifiable(_failedQueue);

  static String? get lastErrorMessage {
    if (_failedQueue.isNotEmpty && _failedQueue.last.lastError != null) {
      return _failedQueue.last.lastError;
    }
    if (_queue.isNotEmpty && _queue.last.lastError != null) {
      return _queue.last.lastError;
    }
    return null;
  }

  static bool _isProcessing = false;
  static bool get isProcessing => _isProcessing;
  static Timer? _syncTimer;

  static Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_keyQueue);
      _queue.clear();
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = jsonDecode(jsonStr) as List;
        final loaded = decoded
            .map((e) => PendingSyncItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        _queue.addAll(loaded);
      }
      pendingCountNotifier.value = _queue.length;

      final failedStr = prefs.getString(_keyFailedQueue);
      _failedQueue.clear();
      if (failedStr != null && failedStr.isNotEmpty) {
        final decoded = jsonDecode(failedStr) as List;
        final loaded = decoded
            .map((e) => PendingSyncItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        _failedQueue.addAll(loaded);
      }
      failedCountNotifier.value = _failedQueue.length;

      startPeriodicSync();
      unawaited(processQueue());
    } catch (e) {
      debugPrint('SyncQueueService init error: $e');
    }
  }

  static void startPeriodicSync() {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_queue.isNotEmpty) {
        processQueue();
      }
    });
  }

  static void stopPeriodicSync() {
    _syncTimer?.cancel();
    _syncTimer = null;
  }

  static Future<void> enqueue({
    String? table,
    String? endpoint,
    String action = 'upsert',
    String method = 'POST',
    Map<String, dynamic>? payload,
    Map<String, dynamic>? body,
    String? recordId,
  }) async {
    final targetTable =
        table ?? (endpoint != null ? _tableFromEndpoint(endpoint) : null) ?? SyncTables.familyMembers;
    final rawData = payload ?? body ?? const <String, dynamic>{};
    final targetAction = (action == 'delete' || method.toUpperCase() == 'DELETE') ? 'delete' : 'upsert';
    final effectiveRecordId = recordId ?? rawData['id']?.toString();
    final effectiveUserId = AuthService.currentUser.id;

    if (effectiveRecordId != null && effectiveRecordId.isNotEmpty) {
      _queue.removeWhere(
        (existing) => existing.table == targetTable && existing.recordId == effectiveRecordId,
      );
    }

    _queue.add(
      PendingSyncItem(
        id: IdUtils.newUuid(),
        userId: effectiveUserId,
        table: targetTable,
        action: targetAction,
        payload: Map<String, dynamic>.from(rawData),
        recordId: effectiveRecordId,
        createdAt: DateTime.now(),
      ),
    );
    pendingCountNotifier.value = _queue.length;
    lastOperationQueuedOffline = true;
    await _persist();
  }

  static Set<String> pendingRecordIdsForTable(String table) {
    final ids = <String>{};
    for (final item in _queue) {
      if (item.table == table && item.action == 'upsert' && item.recordId != null && item.recordId!.isNotEmpty) {
        ids.add(item.recordId!);
      }
    }
    return ids;
  }

  static Future<void> discardFailed() async {
    _failedQueue.clear();
    failedCountNotifier.value = 0;
    await _persistFailed();
  }

  static Future<void> retryFailed() async {
    if (_failedQueue.isEmpty) return;
    for (final item in _failedQueue) {
      item.retryCount = 0;
      item.lastError = null;
      _queue.add(item);
    }
    _failedQueue.clear();
    pendingCountNotifier.value = _queue.length;
    failedCountNotifier.value = 0;
    await _persist();
    await _persistFailed();
    unawaited(processQueue());
  }

  static Future<void> processQueue() async {
    if (_isProcessing || _queue.isEmpty) return;
    if (ApiClient.baseUrl.isEmpty) return;
    final token = await AuthService.getSessionToken();
    if (token == null || token.isEmpty) return;

    _isProcessing = true;
    try {
      final isReachable = await ApiClient.checkHealth();
      if (!isReachable) return;

      final itemsToProcess = List<PendingSyncItem>.from(_queue);
      final syncedTables = <String>{};

      for (final item in itemsToProcess) {
        final currentUserId = AuthService.currentUser.id;
        if (currentUserId.isNotEmpty && item.userId.isNotEmpty && item.userId != currentUserId) {
          continue;
        }

        final outcome = await _replayItem(item, token);
        if (outcome.succeeded) {
          _queue.removeWhere((q) => q.id == item.id);
          syncedTables.add(item.table);
        } else if (outcome.isFatal) {
          item.lastError = outcome.error;
          _queue.removeWhere((q) => q.id == item.id);
          _failedQueue.add(item);
        } else {
          item.retryCount++;
          item.lastError = outcome.error;
          if (item.retryCount >= 5) {
            _queue.removeWhere((q) => q.id == item.id);
            _failedQueue.add(item);
          }
        }
      }

      pendingCountNotifier.value = _queue.length;
      failedCountNotifier.value = _failedQueue.length;
      await _persist();
      await _persistFailed();

      await _refreshSyncedDomains(syncedTables);
    } catch (e) {
      debugPrint('SyncQueueService processQueue error: $e');
    } finally {
      _isProcessing = false;
    }
  }

  static Future<_ReplayOutcome> _replayItem(PendingSyncItem item, String token) async {
    if (item.table == SyncTables.activityLogs) {
      return const _ReplayOutcome.ok();
    }
    final recId = item.recordId ?? item.payload['id']?.toString() ?? '';
    final isServerId = IdUtils.isServerId(recId);
    final payload = Map<String, dynamic>.from(item.payload);
    final specialAction = payload.remove('_action')?.toString();

    if (item.action == 'delete') {
      if (!isServerId) return const _ReplayOutcome.ok();
      final res = await ApiClient.requestDetailed(
        '${item.endpoint}/$recId',
        method: 'DELETE',
        token: token,
      );
      if (res.isSuccess || res.statusCode == 404) {
        return const _ReplayOutcome.ok();
      }
      if (res.statusCode == 409 || res.statusCode == 403 || res.statusCode == 422) {
        return _ReplayOutcome.fatal(res.errorMessage ?? 'Rejected by server (${res.statusCode})');
      }
      return _ReplayOutcome.retry(res.errorMessage ?? 'Delete failed (${res.statusCode})');
    }

    if (item.table == SyncTables.medicines) {
      if (specialAction == 'take' && isServerId) {
        final res = await ApiClient.requestDetailed(
          ApiEndpoints.medicineTake(recId),
          method: 'POST',
          body: {'taken': payload['taken'] ?? true},
          token: token,
        );
        return _mapApiResponse(res);
      }
      if (specialAction == 'restock' && isServerId) {
        final res = await ApiClient.requestDetailed(
          ApiEndpoints.medicineRestock(recId),
          method: 'POST',
          body: {'amount': payload['amount'] ?? 30},
          token: token,
        );
        return _mapApiResponse(res);
      }
    }

    if (item.table == SyncTables.medicineDoseLogs) {
      final medId = payload['medicineId']?.toString() ?? recId;
      if (!IdUtils.isServerId(medId)) {
        return _ReplayOutcome.retry('Waiting for medicine server ID');
      }
      final res = await ApiClient.requestDetailed(
        ApiEndpoints.medicineDoseLogs(medId),
        method: 'POST',
        body: {
          'scheduledAt': payload['scheduledAt'],
          'action': payload['action'],
          'snoozeCount': payload['snoozeCount'] ?? 0,
        },
        token: token,
      );
      return _mapApiResponse(res);
    }

    if (item.table == SyncTables.appointments && specialAction == 'cancel' && isServerId) {
      final res = await ApiClient.requestDetailed(
        ApiEndpoints.appointmentCancel(recId),
        method: 'POST',
        token: token,
      );
      return _mapApiResponse(res);
    }

    if (item.table == SyncTables.vitals) {
      final endpoint = payload.containsKey('readings') ? ApiEndpoints.vitalsBatch : ApiEndpoints.vitals;
      final res = await ApiClient.requestDetailed(
        endpoint,
        method: 'POST',
        body: payload,
        token: token,
      );
      return _mapApiResponse(res);
    }

    if (item.table == SyncTables.healthRecords && !isServerId) {
      final localPath = payload.remove('localPath')?.toString();
      if (localPath != null && localPath.isNotEmpty) {
        final fields = <String, String>{};
        payload.forEach((k, v) {
          if (v != null) fields[k] = v.toString();
        });
        final res = await ApiClient.uploadMultipart(
          ApiEndpoints.records,
          fields: fields,
          filePath: localPath,
          token: token,
        );
        return _mapApiResponse(res);
      }
    }

    final targetUrl = isServerId ? '${item.endpoint}/$recId' : item.endpoint;
    final httpMethod = isServerId ? 'PUT' : 'POST';
    final res = await ApiClient.requestDetailed(
      targetUrl,
      method: httpMethod,
      body: payload,
      token: token,
    );
    return _mapApiResponse(res);
  }

  static _ReplayOutcome _mapApiResponse(ApiResponse res) {
    if (res.isSuccess) return const _ReplayOutcome.ok();
    if (res.statusCode == 400 ||
        res.statusCode == 403 ||
        res.statusCode == 404 ||
        res.statusCode == 409 ||
        res.statusCode == 422) {
      return _ReplayOutcome.fatal(res.errorMessage ?? 'Server rejected (${res.statusCode})');
    }
    return _ReplayOutcome.retry(res.errorMessage ?? 'Network/server error (${res.statusCode})');
  }

  static Future<void> _refreshSyncedDomains(Set<String> tables) async {
    if (tables.contains(SyncTables.familyMembers)) {
      await FamilyService.fetchMembers();
    }
    if (tables.contains(SyncTables.medicines)) {
      await MedicineService.fetchMedicines();
    }
    if (tables.contains(SyncTables.appointments)) {
      await AppointmentService.fetchAppointments();
    }
    if (tables.contains(SyncTables.healthRecords)) {
      await RecordService.fetchRecords();
    }
    if (tables.contains(SyncTables.vitals)) {
      await VitalsService.fetchVitals();
    }
    if (tables.contains(SyncTables.supportTickets)) {
      await SupportTicketService.syncWithBackend();
    }
    if (tables.contains(SyncTables.familyChat)) {
      await FamilyChatService.fetchMessages();
    }
  }

  static Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = jsonEncode(_queue.map((e) => e.toJson()).toList());
      await prefs.setString(_keyQueue, jsonStr);
    } catch (e) {
      debugPrint('SyncQueueService persist error: $e');
    }
  }

  static Future<void> _persistFailed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = jsonEncode(_failedQueue.map((e) => e.toJson()).toList());
      await prefs.setString(_keyFailedQueue, jsonStr);
    } catch (e) {
      debugPrint('SyncQueueService persistFailed error: $e');
    }
  }

  static void resetMemory() {
    stopPeriodicSync();
    _queue.clear();
    _failedQueue.clear();
    pendingCountNotifier.value = 0;
    failedCountNotifier.value = 0;
    lastOperationQueuedOffline = false;
  }

  static Future<void> clearData({bool deleteStorage = true}) async {
    final prefs = await SharedPreferences.getInstance();
    if (deleteStorage) {
      await prefs.remove(_keyQueue);
      await prefs.remove(_keyFailedQueue);
    }
    resetMemory();
  }
}

class _ReplayOutcome {
  final bool succeeded;
  final bool isFatal;
  final String? error;

  const _ReplayOutcome._({required this.succeeded, required this.isFatal, this.error});
  const _ReplayOutcome.ok() : this._(succeeded: true, isFatal: false);
  const _ReplayOutcome.retry(String error) : this._(succeeded: false, isFatal: false, error: error);
  const _ReplayOutcome.fatal(String error) : this._(succeeded: false, isFatal: true, error: error);
}
