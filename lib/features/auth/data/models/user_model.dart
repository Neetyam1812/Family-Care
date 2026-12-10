class UserModel {
  final String id;
  final String name;
  final String email;
  final String role; // 'FAMILY_ADMIN', 'FAMILY_MEMBER', 'CAREGIVER'
  final String? sessionToken;
  final String? avatarUrl;
  final String? phone;
  final DateTime? dateOfBirth;
  final String? gender;
  final String? city;
  final DateTime? createdAt;
  final String? linkedMemberId;

  const UserModel({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
    this.sessionToken,
    this.avatarUrl,
    this.phone,
    this.dateOfBirth,
    this.gender,
    this.city,
    this.createdAt,
    this.linkedMemberId,
  });

  /// Whether this user has administrative authority to manage the family group.
  bool get canManageFamily =>
      role.trim().toUpperCase() == 'FAMILY_ADMIN' ||
      role.trim().toUpperCase() == 'ADMIN';

  bool get isAdmin => canManageFamily;

  /// Friendly display label for user role.
  String get friendlyRoleLabel {
    switch (role.trim().toUpperCase()) {
      case 'FAMILY_ADMIN':
      case 'ADMIN':
        return 'Family Admin';
      case 'CAREGIVER':
        return 'Caregiver';
      case 'FAMILY_MEMBER':
      default:
        return 'Family Member';
    }
  }

  factory UserModel.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(dynamic val) {
      if (val == null) return null;
      if (val is DateTime) return val;
      return DateTime.tryParse(val.toString());
    }

    return UserModel(
      id: json['id']?.toString() ?? '',
      name: json['fullName']?.toString() ??
          json['name']?.toString() ??
          json['full_name']?.toString() ??
          'Family User',
      email: json['email']?.toString() ?? '',
      role: json['householdRole']?.toString() ??
          json['role']?.toString() ??
          'FAMILY_ADMIN',
      sessionToken:
          json['sessionToken']?.toString() ?? json['token']?.toString(),
      avatarUrl:
          json['avatarUrl']?.toString() ?? json['avatar_url']?.toString(),
      phone: json['phone']?.toString(),
      dateOfBirth: parseDate(json['dateOfBirth'] ?? json['date_of_birth']),
      gender: json['gender']?.toString(),
      city: json['city']?.toString(),
      createdAt: parseDate(json['createdAt'] ?? json['created_at']),
      linkedMemberId: json['familyMemberId']?.toString() ??
          json['linkedMemberId']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'email': email,
      'role': role,
      'sessionToken': sessionToken,
      'avatarUrl': avatarUrl,
      'phone': phone,
      'dateOfBirth': dateOfBirth?.toIso8601String(),
      'gender': gender,
      'city': city,
      'createdAt': createdAt?.toIso8601String(),
      'linkedMemberId': linkedMemberId,
      'familyMemberId': linkedMemberId,
    };
  }

  UserModel copyWith({
    String? id,
    String? name,
    String? email,
    String? role,
    String? sessionToken,
    String? avatarUrl,
    String? phone,
    DateTime? dateOfBirth,
    String? gender,
    String? city,
    DateTime? createdAt,
    String? linkedMemberId,
  }) {
    return UserModel(
      id: id ?? this.id,
      name: name ?? this.name,
      email: email ?? this.email,
      role: role ?? this.role,
      sessionToken: sessionToken ?? this.sessionToken,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      phone: phone ?? this.phone,
      dateOfBirth: dateOfBirth ?? this.dateOfBirth,
      gender: gender ?? this.gender,
      city: city ?? this.city,
      createdAt: createdAt ?? this.createdAt,
      linkedMemberId: linkedMemberId ?? this.linkedMemberId,
    );
  }
}
