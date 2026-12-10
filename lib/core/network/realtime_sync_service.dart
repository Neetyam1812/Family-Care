import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:familycare/core/network/api_client.dart';
import 'package:familycare/features/appointments/data/services/appointment_service.dart';
import 'package:familycare/features/auth/data/services/auth_service.dart';
import 'package:familycare/features/family/data/services/family_chat_service.dart';
import 'package:familycare/features/family/data/services/family_service.dart';
import 'package:familycare/features/medicines/data/services/medicine_service.dart';
import 'package:familycare/features/notifications/data/services/notification_service.dart';
import 'package:familycare/features/records/data/services/record_service.dart';
import 'package:familycare/features/support/data/services/support_ticket_service.dart';
import 'package:familycare/features/vitals/data/services/vitals_service.dart';

/// Structured payload received over STOMP WebSocket from Spring Boot.
class RealtimeEvent {
  final String type; // MEDICINE, APPOINTMENT, RECORD, VITAL, FAMILY, NOTIFICATION, CHAT, EMERGENCY
  final String action; // CREATED, UPDATED, DELETED, TAKEN, CANCELLED, etc.
  final String householdId;
  final String entityId;
  final String timestamp;
  final Map<String, dynamic> payload;

  const RealtimeEvent({
    required this.type,
    required this.action,
    required this.householdId,
    required this.entityId,
    required this.timestamp,
    required this.payload,
  });

  factory RealtimeEvent.fromJson(Map<String, dynamic> json) {
    return RealtimeEvent(
      type: (json['type'] ?? 'GENERAL').toString().toUpperCase(),
      action: (json['action'] ?? 'UPDATE').toString().toUpperCase(),
      householdId: (json['householdId'] ?? '').toString(),
      entityId: (json['entityId'] ?? '').toString(),
      timestamp: (json['timestamp'] ?? DateTime.now().toIso8601String()).toString(),
      payload: json['payload'] is Map ? Map<String, dynamic>.from(json['payload'] as Map) : {},
    );
  }

  Map<String, dynamic> toJson() => {
    'type': type,
    'action': action,
    'householdId': householdId,
    'entityId': entityId,
    'timestamp': timestamp,
    'payload': payload,
  };

  @override
  String toString() => 'RealtimeEvent($type, $action, hh=$householdId, id=$entityId)';
}

/// Robust, dependency-free STOMP 1.1/1.2 WebSocket client.
/// Automatically subscribes to the authenticated user's household topic
/// (`/topic/household/{id}`) and private queue (`/topic/user/{id}`).
/// When real-time invalidation events arrive, triggers authoritative REST fetches
/// so Flutter UI stays synchronized with the PostgreSQL database in real-time.
class RealtimeSyncService {
  static WebSocket? _socket;
  static StreamSubscription? _socketSub;
  static Timer? _heartbeatTimer;
  static Timer? _reconnectTimer;
  static int _reconnectAttempts = 0;
  static bool _isConnecting = false;
  static bool _disposed = false;

  /// Broadcast stream of real-time events for reactive widgets/screens.
  static final StreamController<RealtimeEvent> _eventsController =
      StreamController<RealtimeEvent>.broadcast();
  static Stream<RealtimeEvent> get events => _eventsController.stream;

  /// Connection state notifier for debugging or status indicators.
  static final ValueNotifier<bool> isConnectedNotifier = ValueNotifier<bool>(false);
  static bool get isConnected => isConnectedNotifier.value;

  /// Initializes the real-time WebSocket connection.
  /// Guarded against flutter test environments unless [forceInTest] is true.
  static Future<void> init({bool forceInTest = false}) async {
    _disposed = false;
    if (!forceInTest && !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }

    final token = await AuthService.getSessionToken();
    if (token == null || token.isEmpty || ApiClient.baseUrl.isEmpty) {
      return;
    }

    await connect();
  }

  /// Establishes STOMP connection over WebSocket.
  static Future<void> connect() async {
    if (_disposed || _isConnecting || isConnected) return;
    _isConnecting = true;

    final token = await AuthService.getSessionToken();
    if (token == null || token.isEmpty || ApiClient.baseUrl.isEmpty) {
      _isConnecting = false;
      return;
    }

    final wsUri = _resolveWebSocketUri(ApiClient.baseUrl);
    if (wsUri == null) {
      _isConnecting = false;
      return;
    }

    try {
      final socket = await WebSocket.connect(wsUri.toString()).timeout(
        const Duration(seconds: 8),
      );

      _socket = socket;
      _isConnecting = false;
      _reconnectAttempts = 0;

      _socketSub = socket.listen(
        _onDataReceived,
        onError: _onError,
        onDone: _onDone,
        cancelOnError: true,
      );

      // Send STOMP CONNECT frame with Bearer token
      _sendFrame('CONNECT', {
        'accept-version': '1.2,1.1,1.0',
        'heart-beat': '10000,10000',
        'Authorization': 'Bearer $token',
      });
    } catch (e) {
      _isConnecting = false;
      _scheduleReconnect();
    }
  }

  /// Closes the WebSocket connection and stops timers.
  static Future<void> disconnect() async {
    _disposed = true;
    _heartbeatTimer?.cancel();
    _reconnectTimer?.cancel();
    _socketSub?.cancel();
    _socketSub = null;

    try {
      if (_socket != null && _socket!.readyState == WebSocket.open) {
        _sendFrame('DISCONNECT', {'receipt': 'disc-0'});
        await _socket!.close();
      }
    } catch (_) {}

    _socket = null;
    _isConnecting = false;
    isConnectedNotifier.value = false;
  }

  /// Converts HTTP base URL (e.g. `http://10.0.2.2:8080`) to WebSocket URI (`ws://10.0.2.2:8080/ws`).
  static Uri? _resolveWebSocketUri(String httpBaseUrl) {
    try {
      final parsed = Uri.parse(httpBaseUrl.trim());
      final scheme = parsed.scheme == 'https' ? 'wss' : 'ws';
      return parsed.replace(
        scheme: scheme,
        path: parsed.path.endsWith('/ws') ? parsed.path : '${parsed.path.replaceAll(RegExp(r'/+$'), '')}/ws',
      );
    } catch (_) {
      return null;
    }
  }

  static void _sendFrame(String command, Map<String, String> headers, [String body = '']) {
    if (_socket == null || _socket!.readyState != WebSocket.open) return;
    final buffer = StringBuffer();
    buffer.write('$command\n');
    headers.forEach((k, v) => buffer.write('$k:$v\n'));
    buffer.write('\n');
    if (body.isNotEmpty) buffer.write(body);
    buffer.write('\u0000');
    try {
      _socket!.add(buffer.toString());
    } catch (_) {}
  }

  static void _onDataReceived(dynamic rawData) {
    if (rawData is! String) return;
    handleRawStompMessage(rawData);
  }

  /// Public parser and dispatcher for STOMP frames.
  /// Can be tested directly without opening real network sockets.
  static Future<void> handleRawStompMessage(String rawData) async {
    final frames = rawData.split('\u0000');
    for (final frame in frames) {
      final trimmed = frame.trim();
      if (trimmed.isEmpty) continue; // Heartbeat or whitespace

      final lines = trimmed.split('\n');
      if (lines.isEmpty) continue;

      final command = lines.first.trim();

      if (command == 'CONNECTED') {
        isConnectedNotifier.value = true;
        _startHeartbeats();
        await _subscribeToTopics();
      } else if (command == 'MESSAGE') {
        final separatorIndex = trimmed.indexOf('\n\n');
        final crlfSeparatorIndex = trimmed.indexOf('\r\n\r\n');
        final headerEnd = separatorIndex != -1
            ? separatorIndex + 2
            : (crlfSeparatorIndex != -1 ? crlfSeparatorIndex + 4 : -1);

        if (headerEnd != -1 && headerEnd < trimmed.length) {
          final body = trimmed.substring(headerEnd).trim();
          if (body.isNotEmpty) {
            try {
              final json = jsonDecode(body);
              if (json is Map<String, dynamic>) {
                final event = RealtimeEvent.fromJson(json);
                await dispatchEvent(event);
              }
            } catch (e) {
              debugPrint('RealtimeSyncService JSON parse error: $e');
            }
          }
        }
      }
    }
  }

  static Future<void> _subscribeToTopics() async {
    final householdId = await AuthService.getHouseholdId();
    final user = AuthService.currentUser;

    if (householdId != null && householdId.isNotEmpty) {
      _sendFrame('SUBSCRIBE', {
        'id': 'sub-household-$householdId',
        'destination': '/topic/household/$householdId',
      });
      _sendFrame('SUBSCRIBE', {
        'id': 'sub-household-dot-$householdId',
        'destination': '/topic/household.$householdId',
      });
    }

    if (user.id.isNotEmpty) {
      _sendFrame('SUBSCRIBE', {
        'id': 'sub-user-${user.id}',
        'destination': '/topic/user/${user.id}',
      });
    }
  }

  static void _startHeartbeats() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_socket != null && _socket!.readyState == WebSocket.open) {
        try {
          _socket!.add('\n');
        } catch (_) {}
      }
    });
  }

  /// Dispatches an event by triggering the authoritative REST fetch on the corresponding service.
  static Future<void> dispatchEvent(RealtimeEvent event) async {
    _eventsController.add(event);

    try {
      switch (event.type) {
        case 'MEDICINE':
          await MedicineService.fetchMedicines();
          await NotificationService.rescheduleAll();
          break;
        case 'APPOINTMENT':
          await AppointmentService.fetchAppointments();
          break;
        case 'RECORD':
          await RecordService.fetchRecords();
          break;
        case 'VITAL':
          await VitalsService.fetchVitals();
          break;
        case 'FAMILY':
          await FamilyService.fetchMembers();
          break;
        case 'CHAT':
          await FamilyChatService.fetchMessages();
          break;
        case 'NOTIFICATION':
          await NotificationService.fetchServerNotifications();
          break;
        case 'SUPPORT':
        case 'TICKET':
          await SupportTicketService.syncWithBackend();
          break;
        default:
          break;
      }
    } catch (e) {
      debugPrint('RealtimeSyncService dispatch error: $e');
    }
  }

  static void _onError(dynamic error) {
    isConnectedNotifier.value = false;
    _scheduleReconnect();
  }

  static void _onDone() {
    isConnectedNotifier.value = false;
    _scheduleReconnect();
  }

  static void _scheduleReconnect() {
    if (_disposed) return;
    _heartbeatTimer?.cancel();
    _reconnectTimer?.cancel();

    // Exponential backoff: 2s, 4s, 8s, 16s, capped at 30s
    final delaySeconds = (_reconnectAttempts < 5)
        ? (2 << _reconnectAttempts)
        : 30;
    _reconnectAttempts++;

    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
      if (!_disposed) {
        connect();
      }
    });
  }
}
