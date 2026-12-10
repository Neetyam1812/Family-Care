/// Logical sync domain keys shared across services, offline queue, and unit tests.
class SyncTables {
  SyncTables._();

  static const String familyMembers = 'family_members';
  static const String medicines = 'medicines';
  static const String medicineDoseLogs = 'medicine_dose_logs';
  static const String appointments = 'appointments';
  static const String healthRecords = 'health_records';
  static const String vitals = 'vitals';
  static const String activityLogs = 'activity_logs';
  static const String supportTickets = 'support_tickets';
  static const String familyChat = 'family_chat';
  static const String emergencyEvents = 'emergency_events';
  static const String emergencyContacts = 'emergency_contacts';
}
