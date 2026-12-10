import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:familycare/core/constants/app_config.dart';
import 'package:familycare/core/network/api_client.dart';
import 'package:familycare/core/network/api_endpoints.dart';
import 'package:familycare/core/network/fcm_service.dart';
import 'package:familycare/core/network/realtime_sync_service.dart';
import 'package:familycare/core/utils/id_utils.dart';
import 'package:familycare/features/appointments/data/services/appointment_service.dart';
import 'package:familycare/features/auth/data/models/user_model.dart';
import 'package:familycare/features/dashboard/data/services/activity_service.dart';
import 'package:familycare/features/family/data/services/family_chat_service.dart';
import 'package:familycare/features/family/data/services/family_service.dart';
import 'package:familycare/features/medicines/data/services/medicine_service.dart';
import 'package:familycare/features/notifications/data/services/notification_service.dart';
import 'package:familycare/features/records/data/services/record_service.dart';
import 'package:familycare/features/support/data/services/support_ticket_service.dart';
import 'package:familycare/features/vitals/data/services/vitals_service.dart';
import 'package:familycare/services/shake_detector_service.dart';
import 'package:familycare/services/sync_queue_service.dart';

class AuthException implements Exception {
  final String message;
  final String? code;
  final String? statusCode;
  const AuthException(this.message, {this.code, this.statusCode});

  @override
  String toString() => message;
}

class AuthRateLimitException extends AuthException {
  final int retryAfterSeconds;

  const AuthRateLimitException(
    super.message, {
    required this.retryAfterSeconds,
    super.statusCode,
  }) : super(code: 'over_email_send_rate_limit');
}

class AuthRateLimitHelper {
  static final RegExp _secondsPattern = RegExp(
    r'(?:after|every|wait|in)\s+(\d+)\s*seconds?',
    caseSensitive: false,
  );

  static AuthException? parseRateLimit({
    String? message,
    String? code,
    String? statusCode,
  }) {
    final msg = message ?? '';
    final lowMsg = msg.toLowerCase();
    final lowCode = (code ?? '').toLowerCase();
    final is429 = statusCode == '429';
    final isRateCode = lowCode.contains('rate_limit') || lowCode == 'too_many_requests';
    final isSecurityThrottle = lowMsg.contains('for security purposes') && lowMsg.contains('second');

    if (!is429 && !isRateCode && !isSecurityThrottle) {
      return null;
    }

    final secMatch = _secondsPattern.firstMatch(msg);
    if (secMatch != null) {
      final secs = int.tryParse(secMatch.group(1) ?? '') ?? 60;
      return AuthRateLimitException(
        'Please wait $secs seconds before requesting another code.',
        retryAfterSeconds: secs,
        statusCode: statusCode,
      );
    }

    if (isSecurityThrottle || lowMsg.contains('once every')) {
      return AuthRateLimitException(
        'Please wait 60 seconds before requesting another code.',
        retryAfterSeconds: 60,
        statusCode: statusCode,
      );
    }

    return AuthException(
      "We've reached the email sending limit. Please try again in about an hour, or contact support.",
      code: lowCode.isNotEmpty ? lowCode : 'over_email_send_rate_limit',
    );
  }
}

class AuthService {
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();

  static const String _keyIsLoggedIn = 'fc_auth_is_logged_in';
  static const String _keyUserId = 'fc_auth_user_id';
  static const String _keyUserEmail = 'fc_auth_user_email';
  static const String _keyUserName = 'fc_auth_user_name';
  static const String _keyUserRole = 'fc_auth_user_role';
  static const String _keySessionToken = 'fc_auth_session_token';
  static const String _keyRefreshToken = 'fc_auth_refresh_token';
  static const String _keySecureSessionToken = 'fc_auth_secure_session_token';
  static const String _keySecureRefreshToken = 'fc_auth_secure_refresh_token';
  static const String _keyRememberMe = 'fc_auth_remember_me';
  static const String _keyLastLogin = 'fc_auth_last_login';
  static const String _keyHasAccountOnDevice = 'fc_has_account_on_device';
  static const String _keyHouseholdId = 'fc_auth_household_id';

  static const String _keyUserAvatar = 'fc_auth_user_avatar';
  static const String _keyUserPhone = 'fc_auth_user_phone';
  static const String _keyUserDob = 'fc_auth_user_dob';
  static const String _keyUserGender = 'fc_auth_user_gender';
  static const String _keyUserCity = 'fc_auth_user_city';
  static const String _keyUserCreatedAt = 'fc_auth_user_created_at';
  static const String _keyLinkedMemberId = 'fc_auth_linked_member_id';

  static String? _pendingResetToken;

  static const UserModel _emptyUser = UserModel(
    id: '',
    name: '',
    email: '',
    role: 'FAMILY_MEMBER',
  );

  static final ValueNotifier<UserModel> currentUserNotifier = ValueNotifier<UserModel>(_emptyUser);
  static UserModel get currentUser => currentUserNotifier.value;
  static bool get canManageFamily => currentUser.canManageFamily;
  static bool lastRegistrationRequiresConfirmation = false;

  static String formatNameFromEmail(String email) {
    final cleaned = email.trim();
    if (cleaned.isEmpty || !cleaned.contains('@')) return 'User';
    final prefix = cleaned.split('@').first;
    final parts = prefix.split(RegExp(r'[._\-]')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'User';
    return parts.map((p) => p[0].toUpperCase() + p.substring(1).toLowerCase()).join(' ');
  }

  static String _mapBackendRole(String? role) {
    switch ((role ?? '').trim().toUpperCase()) {
      case 'FAMILY_ADMIN':
      case 'ADMIN':
      case 'PRIMARY_CAREGIVER':
      case 'FAMILY ADMIN':
        return 'FAMILY_ADMIN';
      case 'CAREGIVER':
        return 'CAREGIVER';
      case 'FAMILY_MEMBER':
      case 'MEMBER':
      case 'FAMILY MEMBER':
        return 'FAMILY_MEMBER';
      default:
        return role != null && role.trim().isNotEmpty ? role.trim() : 'FAMILY_ADMIN';
    }
  }

  static Future<String?> getSessionToken() async {
    try {
      final secureToken = await _secureStorage.read(key: _keySecureSessionToken);
      if (secureToken != null && secureToken.isNotEmpty) return secureToken;
    } catch (e) {
      debugPrint('AuthService: secure token read fallback: $e');
    }
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keySessionToken);
  }

  static Future<String?> _getRefreshToken() async {
    try {
      final secureRefresh = await _secureStorage.read(key: _keySecureRefreshToken);
      if (secureRefresh != null && secureRefresh.isNotEmpty) return secureRefresh;
    } catch (e) {
      debugPrint('AuthService: secure refresh token read fallback: $e');
    }
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyRefreshToken);
  }

  static Future<void> _saveTokens(String? accessToken, String? refreshToken) async {
    final prefs = await SharedPreferences.getInstance();
    if (accessToken != null && accessToken.isNotEmpty) {
      try {
        await _secureStorage.write(key: _keySecureSessionToken, value: accessToken);
        await prefs.remove(_keySessionToken);
      } catch (e) {
        debugPrint('AuthService: secure token write fallback: $e');
        await prefs.setString(_keySessionToken, accessToken);
      }
    }
    if (refreshToken != null && refreshToken.isNotEmpty) {
      try {
        await _secureStorage.write(key: _keySecureRefreshToken, value: refreshToken);
        await prefs.remove(_keyRefreshToken);
      } catch (e) {
        debugPrint('AuthService: secure refresh token write fallback: $e');
        await prefs.setString(_keyRefreshToken, refreshToken);
      }
    }
  }

  static Future<bool> isLoggedIn() async {
    final prefs = await SharedPreferences.getInstance();
    final localLoggedIn = prefs.getBool(_keyIsLoggedIn) ?? false;
    final token = await getSessionToken();
    return localLoggedIn && token != null && token.isNotEmpty;
  }

  static Future<bool> hasExistingAccount() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyHasAccountOnDevice) ?? false;
  }

  static Future<void> _cacheProfileLocally(UserModel user) async {
    if (user.id.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final uid = user.id;
    if (user.name.isNotEmpty) await prefs.setString('${_keyUserName}_$uid', user.name);
    if (user.email.isNotEmpty) await prefs.setString('${_keyUserEmail}_$uid', user.email);
    await prefs.setString('${_keyUserRole}_$uid', user.role);
    if (user.phone != null) await prefs.setString('${_keyUserPhone}_$uid', user.phone!);
    if (user.dateOfBirth != null) await prefs.setString('${_keyUserDob}_$uid', user.dateOfBirth!.toIso8601String());
    if (user.gender != null) await prefs.setString('${_keyUserGender}_$uid', user.gender!);
    if (user.city != null) await prefs.setString('${_keyUserCity}_$uid', user.city!);
    if (user.avatarUrl != null) await prefs.setString('${_keyUserAvatar}_$uid', user.avatarUrl!);
    if (user.createdAt != null) await prefs.setString('${_keyUserCreatedAt}_$uid', user.createdAt!.toIso8601String());
    if (user.linkedMemberId != null && user.linkedMemberId!.isNotEmpty) {
      await prefs.setString('${_keyLinkedMemberId}_$uid', user.linkedMemberId!);
    }
  }

  static Future<UserModel> _loadProfileForUser(
    String userId,
    String email, {
    String? fallbackName,
    String? fallbackRole,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final storedName = prefs.getString('${_keyUserName}_$userId') ?? prefs.getString(_keyUserName);
    final storedRole = prefs.getString('${_keyUserRole}_$userId') ?? prefs.getString(_keyUserRole);
    final storedPhone = prefs.getString('${_keyUserPhone}_$userId') ?? prefs.getString(_keyUserPhone);
    final storedDob = prefs.getString('${_keyUserDob}_$userId') ?? prefs.getString(_keyUserDob);
    final storedGender = prefs.getString('${_keyUserGender}_$userId') ?? prefs.getString(_keyUserGender);
    final storedCity = prefs.getString('${_keyUserCity}_$userId') ?? prefs.getString(_keyUserCity);
    final storedAvatar = prefs.getString('${_keyUserAvatar}_$userId') ?? prefs.getString(_keyUserAvatar);
    final storedCreated = prefs.getString('${_keyUserCreatedAt}_$userId') ?? prefs.getString(_keyUserCreatedAt);
    final storedLinkedMemberId = prefs.getString('${_keyLinkedMemberId}_$userId') ?? prefs.getString(_keyLinkedMemberId);

    return UserModel(
      id: userId,
      name: (storedName != null && storedName.isNotEmpty)
          ? storedName
          : (fallbackName ?? formatNameFromEmail(email)),
      email: email,
      role: (storedRole != null && storedRole.isNotEmpty)
          ? storedRole
          : (fallbackRole ?? 'Family Admin'),
      phone: storedPhone,
      dateOfBirth: storedDob != null ? DateTime.tryParse(storedDob) : null,
      gender: storedGender,
      city: storedCity,
      avatarUrl: storedAvatar,
      createdAt: storedCreated != null ? DateTime.tryParse(storedCreated) : DateTime.now(),
      linkedMemberId: storedLinkedMemberId,
    );
  }

  static Future<void> saveSession({
    required String email,
    String? id,
    String? name,
    String? role,
    bool rememberMe = true,
    String? token,
    String? refreshToken,
    String? avatarUrl,
    String? phone,
    DateTime? dateOfBirth,
    String? gender,
    String? city,
    DateTime? createdAt,
    String? householdId,
    String? linkedMemberId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final cleanEmail = email.trim();
    final userId = (id != null && id.isNotEmpty)
        ? id
        : (prefs.getString(_keyUserId) ?? IdUtils.newUuid());
    final resolvedName = (name != null && name.trim().isNotEmpty)
        ? name.trim()
        : formatNameFromEmail(cleanEmail);
    final resolvedRole = _mapBackendRole(role);
    final resolvedToken = (token != null && token.trim().isNotEmpty)
        ? token.trim()
        : 'local_session_${DateTime.now().millisecondsSinceEpoch}';

    await prefs.setBool(_keyIsLoggedIn, true);
    await prefs.setString(_keyUserId, userId);
    await prefs.setString(_keyUserEmail, cleanEmail);
    await prefs.setString(_keyUserName, resolvedName);
    await prefs.setString(_keyUserRole, resolvedRole);
    await prefs.setBool(_keyRememberMe, rememberMe);
    await prefs.setString(_keyLastLogin, DateTime.now().toIso8601String());
    await prefs.setBool(_keyHasAccountOnDevice, true);

    if (phone != null) await prefs.setString(_keyUserPhone, phone);
    if (dateOfBirth != null) await prefs.setString(_keyUserDob, dateOfBirth.toIso8601String());
    if (gender != null) await prefs.setString(_keyUserGender, gender);
    if (city != null) await prefs.setString(_keyUserCity, city);
    if (avatarUrl != null) await prefs.setString(_keyUserAvatar, avatarUrl);
    if (createdAt != null) await prefs.setString(_keyUserCreatedAt, createdAt.toIso8601String());
    if (householdId != null && householdId.isNotEmpty) {
      await prefs.setString(_keyHouseholdId, householdId);
    }

    await _saveTokens(resolvedToken, refreshToken);

    final cachedUser = await _loadProfileForUser(
      userId,
      cleanEmail,
      fallbackName: resolvedName,
      fallbackRole: resolvedRole,
    );
    final user = cachedUser.copyWith(
      id: userId,
      name: resolvedName,
      email: cleanEmail,
      role: resolvedRole,
      phone: phone ?? cachedUser.phone,
      dateOfBirth: dateOfBirth ?? cachedUser.dateOfBirth,
      gender: gender ?? cachedUser.gender,
      city: city ?? cachedUser.city,
      avatarUrl: avatarUrl ?? cachedUser.avatarUrl,
      createdAt: createdAt ?? cachedUser.createdAt ?? DateTime.now(),
      linkedMemberId: linkedMemberId ?? cachedUser.linkedMemberId,
    );

    await _cacheProfileLocally(user);
    currentUserNotifier.value = user;
  }

  static Future<Map<String, String?>> getCurrentUser() async {
    final prefs = await SharedPreferences.getInstance();
    final token = await getSessionToken();
    return {
      'id': prefs.getString(_keyUserId),
      'email': prefs.getString(_keyUserEmail),
      'name': prefs.getString(_keyUserName),
      'role': prefs.getString(_keyUserRole),
      'sessionToken': token,
      'avatarUrl': prefs.getString(_keyUserAvatar),
      'phone': prefs.getString(_keyUserPhone),
      'gender': prefs.getString(_keyUserGender),
      'city': prefs.getString(_keyUserCity),
      'dob': prefs.getString(_keyUserDob),
    };
  }

  static Future<UserModel> getUserModel() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(_keyUserId) ?? '';
    final email = prefs.getString(_keyUserEmail) ?? '';
    if (id.isEmpty && email.isEmpty) return _emptyUser;
    final user = await _loadProfileForUser(
      id,
      email,
      fallbackName: prefs.getString(_keyUserName),
      fallbackRole: prefs.getString(_keyUserRole),
    );
    currentUserNotifier.value = user;
    return user;
  }

  static Future<String?> getHouseholdId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyHouseholdId);
  }

  static Future<String?> getRememberedEmail() async {
    final prefs = await SharedPreferences.getInstance();
    final remember = prefs.getBool(_keyRememberMe) ?? true;
    return remember ? prefs.getString(_keyUserEmail) : null;
  }

  /// Attempts to refresh expired access token using saved Spring Boot refreshToken.
  static Future<bool> tryRefreshAccessToken() async {
    final refreshToken = await _getRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty || ApiClient.baseUrl.isEmpty) {
      return false;
    }
    final res = await ApiClient.requestDetailed(
      ApiEndpoints.refresh,
      method: 'POST',
      body: {'refreshToken': refreshToken},
      allowTokenRefresh: false,
    );
    if (res.isSuccess && res.data is Map) {
      final newAccess = res.data['accessToken']?.toString();
      final newRefresh = res.data['refreshToken']?.toString() ?? refreshToken;
      if (newAccess != null && newAccess.isNotEmpty) {
        await _saveTokens(newAccess, newRefresh);
        return true;
      }
    }
    return false;
  }

  /// Validates the current JWT session against Spring Boot `/api/v1/me` (allowing offline fallback).
  static Future<bool> validateSession() async {
    final token = await getSessionToken();
    final prefs = await SharedPreferences.getInstance();
    final localLoggedIn = prefs.getBool(_keyIsLoggedIn) ?? false;
    if (!localLoggedIn || token == null || token.isEmpty) return false;

    if (ApiClient.baseUrl.isEmpty) {
      return !token.startsWith('local_session_');
    }

    final res = await ApiClient.requestDetailed(ApiEndpoints.me);
    if (res.isSuccess && res.data is Map) {
      final me = Map<String, dynamic>.from(res.data as Map);
      final latestToken = await getSessionToken() ?? token;
      await saveSession(
        id: me['id']?.toString(),
        email: me['email']?.toString() ?? currentUser.email,
        name: me['fullName']?.toString(),
        role: me['householdRole']?.toString(),
        phone: me['phone']?.toString(),
        createdAt: DateTime.tryParse(me['createdAt']?.toString() ?? ''),
        token: latestToken,
        householdId: me['householdId']?.toString(),
      );
      return true;
    }
    if (res.isNetworkError) {
      // Offline access only permitted for sessions backed by a real server JWT.
      return !token.startsWith('local_session_');
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      await clearSession();
    }
    return false;
  }

  static Future<bool> restoreSession() async {
    try {
      final valid = await validateSession();
      if (!valid) return false;
      final user = await getUserModel();
      if (user.id.isNotEmpty) {
        currentUserNotifier.value = user;
        await initUserData();
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('AuthService restoreSession error: $e');
      return false;
    }
  }

  /// Authenticates against Spring Boot `POST /api/auth/login` and initializes synced data.
  static Future<bool> login({
    required String email,
    required String password,
    bool rememberMe = true,
  }) async {
    if (ApiClient.baseUrl.isEmpty) {
      throw const AuthException(
        'Server address is not configured. Check your server URL in Settings.',
      );
    }

    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || password.isEmpty) {
      throw const AuthException('Email and password are required.');
    }

    var res = await ApiClient.requestDetailed(
      ApiEndpoints.login,
      method: 'POST',
      body: {'identifier': cleanEmail, 'email': cleanEmail, 'password': password},
      timeout: const Duration(seconds: 20),
    );
    // If Neon serverless isolate/DB was waking from sleep, retry once automatically
    if (res.isNetworkError && ApiClient.testClient == null) {
      await Future.delayed(const Duration(milliseconds: 300));
      res = await ApiClient.requestDetailed(
        ApiEndpoints.login,
        method: 'POST',
        body: {'identifier': cleanEmail, 'email': cleanEmail, 'password': password},
        timeout: const Duration(seconds: 25),
      );
    }

    if (!res.isSuccess || res.data is! Map) {
      final code = res.data is Map ? res.data['error']?.toString() : null;
      final rateLimit = AuthRateLimitHelper.parseRateLimit(
        message: res.errorMessage,
        code: code,
        statusCode: res.statusCode.toString(),
      );
      if (rateLimit != null) throw rateLimit;

      String message = res.errorMessage ?? 'Invalid email or password.';
      if (res.statusCode == 401) {
        message = 'Invalid email or password. Please try again.';
      } else if (res.statusCode == 403) {
        if (code == 'ACCOUNT_NOT_ACTIVATED') {
          message = 'Account not activated yet. Tap "Activate account" below.';
        } else if (code == 'account_inactive' || code == 'account_suspended') {
          message = 'Your account has been deactivated or suspended.';
        } else if (code == 'unverified' || code == 'email_not_verified') {
          message = 'Account not verified. Please check your email.';
        } else {
          message = res.errorMessage ?? 'Access denied.';
        }
      } else if (res.statusCode == 404) {
        message = 'Account not found. Please check your email or register.';
      } else if (res.statusCode == 503 || res.isNetworkError) {
        message = res.errorMessage ?? 'Server is currently unavailable.';
      }

      throw AuthException(
        message,
        code: code,
        statusCode: res.statusCode.toString(),
      );
    }

    final map = Map<String, dynamic>.from(res.data as Map);
    final accessToken = map['accessToken']?.toString() ?? '';
    final refreshToken = map['refreshToken']?.toString();
    final userId = map['userId']?.toString() ?? '';
    final userEmail = map['email']?.toString() ?? cleanEmail;
    final fullName = map['fullName']?.toString();
    final role = map['role']?.toString();

    if (accessToken.trim().isEmpty) {
      throw const AuthException(
        'Server response missing valid access token.',
        code: 'missing_token',
      );
    }

    String? resolvedRole = role;
    String? phone = map['phone']?.toString();
    DateTime? createdAt;
    String? householdId = map['householdId']?.toString();
    String? linkedMemberId = map['familyMemberId']?.toString();
    if (accessToken.isNotEmpty &&
        (ApiClient.testClient != null || resolvedRole == 'FAMILY_MEMBER')) {
      final meRes = await ApiClient.requestDetailed(ApiEndpoints.me, token: accessToken);
      if (meRes.isSuccess && meRes.data is Map) {
        final me = Map<String, dynamic>.from(meRes.data as Map);
        resolvedRole = me['householdRole']?.toString() ?? resolvedRole;
        phone = me['phone']?.toString();
        createdAt = DateTime.tryParse(me['createdAt']?.toString() ?? '');
        householdId = me['householdId']?.toString();
        linkedMemberId = me['familyMemberId']?.toString() ?? linkedMemberId;
      }
    }

    await saveSession(
      id: userId,
      email: userEmail,
      name: fullName,
      role: resolvedRole,
      phone: phone,
      createdAt: createdAt,
      rememberMe: rememberMe,
      token: accessToken,
      refreshToken: refreshToken,
      householdId: householdId,
      linkedMemberId: linkedMemberId,
    );

    if (ApiClient.testClient != null) {
      await initUserData();
    } else {
      unawaited(FcmService.init());
      unawaited(initUserData().catchError((e) {
        debugPrint('AuthService background initUserData error: $e');
      }));
    }
    return true;
  }

  /// Registers a family user account in Spring Boot PostgreSQL `HealthCare` DB via `POST /api/auth/register`.
  static Future<bool> register({
    required String name,
    required String email,
    required String password,
    String role = 'FAMILY_ADMIN',
    String? phone,
    String? inviteToken,
  }) async {
    if (ApiClient.baseUrl.isEmpty) {
      throw const AuthException(
        'Server address is not configured. Check your server URL in Settings.',
      );
    }

    final cleanName = name.trim();
    final cleanEmail = email.trim();
    if (cleanName.length < 2) {
      throw const AuthException('Full name must be at least 2 characters.');
    }
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      throw const AuthException('Please enter a valid email address.');
    }
    if (password.length < 8) {
      throw const AuthException('Password must be at least 8 characters.');
    }

    final res = await ApiClient.requestDetailed(
      ApiEndpoints.register,
      method: 'POST',
      body: {
        'fullName': cleanName,
        'email': cleanEmail,
        'password': password,
        'role': role,
        if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
        if (inviteToken != null && inviteToken.trim().isNotEmpty) 'inviteToken': inviteToken.trim(),
      },
    );

    if (!res.isSuccess) {
      final code = res.data is Map ? res.data['error']?.toString() : null;
      String message = res.errorMessage ?? 'Registration failed. Please check your details.';
      if (res.statusCode == 409 || code == 'email_exists') {
        message = 'An account with this email address already exists.';
      }
      throw AuthException(
        message,
        code: code,
        statusCode: res.statusCode.toString(),
      );
    }

    lastRegistrationRequiresConfirmation = false;
    return true;
  }

  static Future<void> initUserData() async {
    await SyncQueueService.init();
    await Future.wait([
      ActivityService.init(),
      FamilyService.init(),
      MedicineService.init(),
      AppointmentService.init(),
      RecordService.init(),
      VitalsService.init(),
      FamilyChatService.init(),
      SupportTicketService.init(),
      NotificationService.fetchServerNotifications(),
      ShakeDetectorService.init(),
    ]);
    await NotificationService.rescheduleAll();
    unawaited(RealtimeSyncService.init());
  }

  static Future<void> clearUserData({bool deleteStorage = true}) async {
    unawaited(RealtimeSyncService.disconnect());
    await Future.wait([
      SyncQueueService.clearData(deleteStorage: deleteStorage),
      FamilyService.clearData(deleteStorage: deleteStorage),
      MedicineService.clearData(deleteStorage: deleteStorage),
      AppointmentService.clearData(deleteStorage: deleteStorage),
      RecordService.clearData(deleteStorage: deleteStorage),
      VitalsService.clearData(deleteStorage: deleteStorage),
      ActivityService.clearData(deleteStorage: deleteStorage),
      FamilyChatService.clearData(deleteStorage: deleteStorage),
      SupportTicketService.clearData(deleteStorage: deleteStorage),
      ShakeDetectorService.clearData(deleteStorage: deleteStorage),
    ]);
  }

  static Future<void> signOut({bool keepLocalData = true, String? reasonMessage}) async {
    unawaited(RealtimeSyncService.disconnect());
    unawaited(FcmService.unregisterOnLogout());
    SyncQueueService.stopPeriodicSync();
    final refreshToken = await _getRefreshToken();
    final accessToken = await getSessionToken();

    if (keepLocalData && ApiClient.baseUrl.isNotEmpty && accessToken != null) {
      try {
        await SyncQueueService.processQueue()
            .timeout(const Duration(seconds: 6), onTimeout: () {});
      } catch (e) {
        debugPrint('AuthService.signOut: queue flush timeout/error: $e');
      }
    }

    if (ApiClient.baseUrl.isNotEmpty && refreshToken != null && refreshToken.isNotEmpty) {
      unawaited(
        ApiClient.requestDetailed(
          ApiEndpoints.logout,
          method: 'POST',
          body: {'refreshToken': refreshToken},
        ).catchError((_) => const ApiResponse(statusCode: 0)),
      );
    }

    if (reasonMessage != null && reasonMessage.isNotEmpty) {
      ApiClient.lastErrorNotifier.value = reasonMessage;
    }

    if (!keepLocalData) {
      await removeLocalData();
    } else {
      await clearSession();
    }
  }

  static Future<void> removeLocalData() async {
    await clearUserData(deleteStorage: true);
    await clearSession();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyHasAccountOnDevice);
    await prefs.remove(_keyUserId);
    await prefs.remove(_keyUserEmail);
    await prefs.remove(_keyUserName);
    await prefs.remove(_keyUserRole);
    await prefs.remove(_keyUserAvatar);
    await prefs.remove(_keyUserPhone);
    await prefs.remove(_keyUserDob);
    await prefs.remove(_keyUserGender);
    await prefs.remove(_keyUserCity);
    await prefs.remove(_keyUserCreatedAt);
    await prefs.remove(_keyHouseholdId);
  }

  static Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyIsLoggedIn, false);
    await prefs.remove(_keySessionToken);
    await prefs.remove(_keyRefreshToken);
    await prefs.remove(_keyHouseholdId);
    try {
      await _secureStorage.delete(key: _keySecureSessionToken);
      await _secureStorage.delete(key: _keySecureRefreshToken);
    } catch (e) {
      debugPrint('AuthService: secure storage clear error: $e');
    }

    SyncQueueService.resetMemory();
    FamilyService.resetMemory();
    MedicineService.resetMemory();
    AppointmentService.resetMemory();
    RecordService.resetMemory();
    VitalsService.resetMemory();
    ActivityService.resetMemory();
    FamilyChatService.resetMemory();
    SupportTicketService.resetMemory();
    ShakeDetectorService.resetMemory();
    unawaited(NotificationService.cancelAll());

    currentUserNotifier.value = _emptyUser;
  }

  static Future<Map<String, dynamic>> startInviteActivation(String identifier) async {
    if (ApiClient.baseUrl.isEmpty) {
      throw const AuthException('Server address is not configured.');
    }
    final res = await ApiClient.requestDetailed(
      ApiEndpoints.inviteStart,
      method: 'POST',
      body: {'identifier': identifier.trim()},
    );
    if (!res.isSuccess || res.data is! Map) {
      final code = res.data is Map ? res.data['error']?.toString() : null;
      if (code == 'ALREADY_ACTIVATED' || res.statusCode == 409) {
        throw const AuthException('Account is already activated. Please sign in.');
      }
      if (code == 'INVITE_EXPIRED' || res.statusCode == 410) {
        throw const AuthException('Invite has expired. Ask your family admin to resend.');
      }
      if (code == 'INVITE_NOT_FOUND' || res.statusCode == 404) {
        throw const AuthException('No invitation found for this email or mobile number.');
      }
      throw AuthException(res.errorMessage ?? 'Could not start invite activation.');
    }
    return Map<String, dynamic>.from(res.data as Map);
  }

  static Future<void> verifyInviteCode(String identifier, String code) async {
    if (ApiClient.baseUrl.isEmpty) {
      throw const AuthException('Server address is not configured.');
    }
    final res = await ApiClient.requestDetailed(
      ApiEndpoints.inviteVerify,
      method: 'POST',
      body: {'identifier': identifier.trim(), 'code': code.trim()},
    );
    if (!res.isSuccess) {
      final errCode = res.data is Map ? res.data['error']?.toString() : null;
      if (errCode == 'ALREADY_ACTIVATED' || res.statusCode == 409) {
        throw const AuthException('Account is already activated. Please sign in.');
      }
      if (errCode == 'INVITE_EXPIRED' || res.statusCode == 410) {
        throw const AuthException('Invite has expired. Ask your family admin to resend.');
      }
      throw AuthException(res.errorMessage ?? 'Invalid 6-digit invite code.');
    }
  }

  static Future<void> completeInviteActivation({
    required String identifier,
    required String code,
    required String password,
  }) async {
    if (ApiClient.baseUrl.isEmpty) {
      throw const AuthException('Server address is not configured.');
    }
    final res = await ApiClient.requestDetailed(
      ApiEndpoints.inviteComplete,
      method: 'POST',
      body: {
        'identifier': identifier.trim(),
        'code': code.trim(),
        'password': password,
      },
    );
    if (!res.isSuccess || res.data is! Map) {
      throw AuthException(res.errorMessage ?? 'Could not activate account.');
    }
    final map = Map<String, dynamic>.from(res.data as Map);
    final accessToken = map['accessToken']?.toString() ?? '';
    final refreshToken = map['refreshToken']?.toString();
    final userId = map['userId']?.toString() ?? '';
    final userEmail = map['email']?.toString() ?? identifier.trim();
    final fullName = map['fullName']?.toString() ?? 'Family Member';
    final role = _mapBackendRole(map['role']?.toString());
    if (accessToken.isEmpty || userId.isEmpty) {
      throw const AuthException('Invalid activation response from server.');
    }

    String? householdId = map['householdId']?.toString();
    String? linkedMemberId = map['familyMemberId']?.toString();
    final meRes = await ApiClient.requestDetailed(ApiEndpoints.me, token: accessToken);
    if (meRes.isSuccess && meRes.data is Map) {
      final me = Map<String, dynamic>.from(meRes.data as Map);
      householdId = me['householdId']?.toString() ?? householdId;
      linkedMemberId = me['familyMemberId']?.toString() ?? linkedMemberId;
    }

    await saveSession(
      id: userId,
      email: userEmail,
      name: fullName,
      role: role,
      token: accessToken,
      refreshToken: refreshToken,
      householdId: householdId,
      linkedMemberId: linkedMemberId,
    );
    await initUserData();
    unawaited(FcmService.init());
  }

  static Future<void> sendPasswordResetOtp(String email) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      throw const AuthException('Please enter a valid email address.');
    }
    if (ApiClient.baseUrl.isEmpty) {
      throw const AuthException('Server address is not configured.');
    }

    final res = await ApiClient.requestDetailed(
      ApiEndpoints.forgotPassword,
      method: 'POST',
      body: {'email': cleanEmail},
      timeout: const Duration(seconds: 25),
    );
    if (!res.isSuccess) {
      final rateLimit = AuthRateLimitHelper.parseRateLimit(
        message: res.errorMessage,
        statusCode: res.statusCode.toString(),
      );
      if (rateLimit != null) throw rateLimit;
      throw AuthException(
        res.errorMessage ?? 'Unable to send verification code.',
        statusCode: res.statusCode.toString(),
      );
    }
  }

  static Future<void> verifyPasswordResetOtp(String email, String token) async {
    final cleanEmail = email.trim();
    final cleanToken = token.trim();
    if (cleanToken.length != AppConfig.otpLength) {
      throw AuthException('Please enter the full ${AppConfig.otpLength}-digit code.');
    }
    if (ApiClient.baseUrl.isEmpty) {
      throw const AuthException('Server address is not configured.');
    }

    final res = await ApiClient.requestDetailed(
      ApiEndpoints.verifyResetCode,
      method: 'POST',
      body: {'email': cleanEmail, 'code': cleanToken},
      timeout: const Duration(seconds: 30),
    );
    if (!res.isSuccess || res.data is! Map) {
      throw AuthException(
        res.errorMessage ?? 'Invalid or expired verification code.',
        statusCode: res.statusCode.toString(),
      );
    }
    _pendingResetToken = res.data['resetToken']?.toString();
  }

  static Future<void> updatePasswordAfterOtp(String newPassword) async {
    if (ApiClient.baseUrl.isEmpty) {
      throw const AuthException('Server address is not configured.');
    }
    if (_pendingResetToken == null || _pendingResetToken!.isEmpty) {
      throw const AuthException('Reset session expired. Request a new code.');
    }

    final res = await ApiClient.requestDetailed(
      ApiEndpoints.resetPassword,
      method: 'POST',
      body: {'resetToken': _pendingResetToken, 'newPassword': newPassword},
      timeout: const Duration(seconds: 30),
    );
    if (!res.isSuccess) {
      throw AuthException(
        res.errorMessage ?? 'Unable to reset password.',
        statusCode: res.statusCode.toString(),
      );
    }
    _pendingResetToken = null;
  }

  static Future<UserModel> updateProfile({
    required String name,
    String? phone,
    DateTime? dateOfBirth,
    String? gender,
    String? city,
    String? avatarUrl,
  }) async {
    final cleanName = name.trim();
    if (cleanName.length < 2 || cleanName.length > 100) {
      throw const AuthException('Full name must be between 2 and 100 characters.');
    }

    final res = await ApiClient.requestDetailed(
      ApiEndpoints.me,
      method: 'PUT',
      body: {
        'fullName': cleanName,
        'phone': (phone ?? currentUser.phone ?? '').trim(),
      },
    );

    if (!res.isSuccess && !res.isNetworkError) {
      throw AuthException(res.errorMessage ?? 'Unable to update profile.');
    }

    final updated = currentUser.copyWith(
      name: cleanName,
      phone: phone ?? currentUser.phone,
      dateOfBirth: dateOfBirth ?? currentUser.dateOfBirth,
      gender: gender ?? currentUser.gender,
      city: city ?? currentUser.city,
      avatarUrl: avatarUrl ?? currentUser.avatarUrl,
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyUserName, updated.name);
    if (updated.phone != null) await prefs.setString(_keyUserPhone, updated.phone!);
    if (updated.dateOfBirth != null) await prefs.setString(_keyUserDob, updated.dateOfBirth!.toIso8601String());
    if (updated.gender != null) await prefs.setString(_keyUserGender, updated.gender!);
    if (updated.city != null) await prefs.setString(_keyUserCity, updated.city!);
    if (updated.avatarUrl != null) await prefs.setString(_keyUserAvatar, updated.avatarUrl!);

    await _cacheProfileLocally(updated);
    currentUserNotifier.value = updated;
    return updated;
  }

  static Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (ApiClient.baseUrl.isEmpty) {
      throw const AuthException('Cannot connect to server. Check your server URL.');
    }
    final res = await ApiClient.requestDetailed(
      ApiEndpoints.changePassword,
      method: 'POST',
      body: {
        'currentPassword': currentPassword,
        'newPassword': newPassword,
      },
    );
    if (!res.isSuccess) {
      throw AuthException(res.errorMessage ?? 'Unable to change password.');
    }
  }
}
