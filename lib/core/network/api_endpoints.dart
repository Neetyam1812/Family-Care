/// Backend Spring Boot REST API endpoint constants.
class ApiEndpoints {
  ApiEndpoints._();

  // Public Health & Auth
  static const String health = '/api/health';
  static const String login = '/api/auth/login';
  static const String register = '/api/auth/register';
  static const String refresh = '/api/auth/refresh';
  static const String logout = '/api/auth/logout';
  static const String forgotPassword = '/api/auth/password/forgot';
  static const String verifyResetCode = '/api/auth/password/verify';
  static const String resetPassword = '/api/auth/password/reset';
  static const String inviteStart = '/api/auth/invite/start';
  static const String inviteVerify = '/api/auth/invite/verify';
  static const String inviteComplete = '/api/auth/invite/complete';

  // User Profile & Password
  static const String me = '/api/v1/me';
  static const String changePassword = '/api/v1/me/password';

  // Dashboard & Activity
  static const String dashboard = '/api/v1/dashboard';
  static const String activities = '/api/v1/activities';

  // Family Members
  static const String familyMembers = '/api/v1/family-members';
  static String familyMemberById(String id) => '/api/v1/family-members/$id';
  static String familyMemberResendInvite(String id) => '/api/v1/family-members/$id/invite/resend';
  static String familyMemberAccess(String id) => '/api/v1/family-members/$id/access';

  // FCM Devices
  static const String devices = '/api/v1/devices';
  static String deviceByToken(String token) => '/api/v1/devices/${Uri.encodeComponent(token)}';

  // Medicines & Dose Logs
  static const String medicines = '/api/v1/medicines';
  static String medicineById(String id) => '/api/v1/medicines/$id';
  static String medicineTake(String id) => '/api/v1/medicines/$id/take';
  static String medicineRestock(String id) => '/api/v1/medicines/$id/restock';
  static String medicineActive(String id) => '/api/v1/medicines/$id/active';
  static String medicineDoseLogs(String id) => '/api/v1/medicines/$id/dose-logs';

  // Appointments
  static const String appointments = '/api/v1/appointments';
  static String appointmentById(String id) => '/api/v1/appointments/$id';
  static String appointmentCancel(String id) => '/api/v1/appointments/$id/cancel';
  static String appointmentComplete(String id) => '/api/v1/appointments/$id/complete';

  // Health Records & File Storage
  static const String records = '/api/v1/records';
  static String recordById(String id) => '/api/v1/records/$id';
  static String recordFile(String id) => '/api/v1/records/$id/file';

  // Vital Readings
  static const String vitals = '/api/v1/vitals';
  static const String vitalsBatch = '/api/v1/vitals/batch';
  static String vitalById(String id) => '/api/v1/vitals/$id';

  // Family Chat
  static const String chatMessages = '/api/v1/chat/messages';

  // Notifications
  static const String notifications = '/api/v1/notifications';
  static String notificationRead(String id) => '/api/v1/notifications/$id/read';
  static const String notificationsReadAll = '/api/v1/notifications/read-all';

  // Support Tickets
  static const String supportTickets = '/api/v1/support/tickets';
  static String supportTicketById(String id) => '/api/v1/support/tickets/$id';
  static String supportTicketReply(String id) => '/api/v1/support/tickets/$id/reply';
  static String supportTicketReopen(String id) => '/api/v1/support/tickets/$id/reopen';

  // Emergency SOS & Contacts
  static const String emergencySos = '/api/v1/emergency/sos';
  static const String emergencyEvents = '/api/v1/emergency/events';
  static String emergencyEventCancel(String id) => '/api/v1/emergency/events/$id/cancel';
  static const String emergencyContacts = '/api/v1/emergency/contacts';
  static String emergencyContactById(String id) => '/api/v1/emergency/contacts/$id';
}
