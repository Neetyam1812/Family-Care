import 'package:flutter/material.dart';
import 'package:familycare/services/auth_service.dart';

class FamilyMemberModel {
  final String id;
  final String name;
  final String relation;
  final int age;
  final String bloodType;
  final String condition;
  final List<String> allergies;
  final String caregiver;
  final String status;
  final String metric;
  final Color color;
  final IconData icon;
  final String emergencyPhone;
  final String? email;
  final String? phone;
  final String? linkedUserId;
  final String accessStatus; // 'NONE' | 'INVITED' | 'ACTIVE'

  /// Alias for the member's primary contact number.
  String get contactNumber => emergencyPhone;

  /// Validates a phone/contact number:
  /// - Disallows alphabetic letters
  /// - Requires 7 to 15 digits (E.164 standard)
  /// - Allows international prefix '+' and standard separators
  static bool isValidPhone(String phone) {
    final trimmed = phone.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.contains(RegExp(r'[a-zA-Z]'))) return false;
    final digits = trimmed.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 7 || digits.length > 15) return false;
    return RegExp(r'^\+?[0-9\s\-()]+$').hasMatch(trimmed);
  }

  // Tracker Band & Wearable Telemetry
  final bool hasTrackerBand;
  final String? trackerBandModel;
  final int batteryLevel;
  final String lastSyncTime;
  final int stepsToday;
  final int stepGoal;
  final String sleepHours;

  // Daily Lifestyle & Wellness Journal
  final String mood;
  final int waterCups;
  final List<String> todaySymptoms;
  final Map<String, bool> mealsChecked;

  const FamilyMemberModel({
    required this.id,
    required this.name,
    required this.relation,
    required this.age,
    required this.bloodType,
    required this.condition,
    required this.allergies,
    required this.caregiver,
    required this.status,
    required this.metric,
    required this.color,
    required this.icon,
    this.emergencyPhone = '',
    this.email,
    this.phone,
    this.linkedUserId,
    this.accessStatus = 'NONE',
    this.hasTrackerBand = false,
    this.trackerBandModel,
    this.batteryLevel = 88,
    this.lastSyncTime = '4 mins ago',
    this.stepsToday = 4820,
    this.stepGoal = 6000,
    this.sleepHours = '7h 20m',
    this.mood = 'Calm & Good',
    this.waterCups = 5,
    this.todaySymptoms = const [],
    this.mealsChecked = const {
      'Breakfast': true,
      'Lunch': true,
      'Dinner': false,
    },
  });

  static const Map<String, IconData> iconMap = {
    'elderly': Icons.elderly_rounded,
    'person': Icons.person_rounded,
    'child': Icons.child_care_rounded,
    'face': Icons.face_rounded,
    'favorite': Icons.favorite_rounded,
    'elderly_woman': Icons.elderly_woman_rounded,
    'family': Icons.family_restroom_rounded,
  };

  static String iconToKey(IconData icon) {
    for (final entry in iconMap.entries) {
      if (entry.value.codePoint == icon.codePoint) {
        return entry.key;
      }
    }
    return 'person';
  }

  static IconData keyToIcon(String? key) {
    if (key == null) return Icons.person_rounded;
    return iconMap[key] ?? Icons.person_rounded;
  }

  factory FamilyMemberModel.fromJson(Map<String, dynamic> json) {
    Map<String, bool> parsedMeals = {
      'Breakfast': true,
      'Lunch': true,
      'Dinner': false,
    };
    if (json['mealsChecked'] is Map) {
      parsedMeals = (json['mealsChecked'] as Map).map(
        (key, value) => MapEntry(key.toString(), value == true),
      );
    }

    Color parsedColor = const Color(0xFF2563EB);
    if (json['color'] is int) {
      parsedColor = Color(json['color'] as int);
    } else if (json['color'] is Color) {
      parsedColor = json['color'] as Color;
    }

    IconData parsedIcon = Icons.person_rounded;
    if (json['icon'] is String) {
      parsedIcon = keyToIcon(json['icon'] as String);
    } else if (json['icon'] is IconData) {
      parsedIcon = json['icon'] as IconData;
    }

    return FamilyMemberModel(
      id: json['id']?.toString() ?? UniqueKey().toString(),
      name: json['name']?.toString() ?? '',
      relation: json['relation']?.toString() ?? 'Member',
      age: (json['age'] is num)
          ? (json['age'] as num).toInt()
          : int.tryParse(json['age']?.toString() ?? '0') ?? 0,
      bloodType: json['bloodType']?.toString() ?? '',
      condition: json['condition']?.toString() ?? 'None',
      allergies: (json['allergies'] is List)
          ? (json['allergies'] as List).map((e) => e.toString()).toList()
          : (json['allergies'] != null ? [json['allergies'].toString()] : []),
      caregiver:
          json['caregiver']?.toString() ??
          (AuthService.currentUser.name.isNotEmpty
              ? AuthService.currentUser.name
              : 'Primary Caregiver'),
      status: json['status']?.toString() ?? 'Vitals Stable',
      metric: json['metric']?.toString() ?? 'Normal',
      color: parsedColor,
      icon: parsedIcon,
      emergencyPhone: json['contactNumber']?.toString() ??
          json['emergencyPhone']?.toString() ??
          json['emergency_phone']?.toString() ??
          json['phone']?.toString() ??
          '',
      email: json['email']?.toString(),
      phone: json['phone']?.toString(),
      linkedUserId: json['linkedUserId']?.toString(),
      accessStatus: (json['accessStatus']?.toString() ?? 'NONE').toUpperCase(),
      hasTrackerBand: json['hasTrackerBand'] == true,
      trackerBandModel: json['trackerBandModel']?.toString(),
      batteryLevel: (json['batteryLevel'] is num)
          ? (json['batteryLevel'] as num).toInt()
          : 88,
      lastSyncTime: json['lastSyncTime']?.toString() ?? '4 mins ago',
      stepsToday: (json['stepsToday'] is num)
          ? (json['stepsToday'] as num).toInt()
          : 4820,
      stepGoal: (json['stepGoal'] is num)
          ? (json['stepGoal'] as num).toInt()
          : 6000,
      sleepHours: json['sleepHours']?.toString() ?? '7h 20m',
      mood: json['mood']?.toString() ?? 'Calm & Good',
      waterCups: (json['waterCups'] is num)
          ? (json['waterCups'] as num).toInt()
          : 5,
      todaySymptoms: (json['todaySymptoms'] is List)
          ? (json['todaySymptoms'] as List).map((e) => e.toString()).toList()
          : [],
      mealsChecked: parsedMeals,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'relation': relation,
      'age': age,
      'bloodType': bloodType,
      'condition': condition,
      'allergies': allergies,
      'caregiver': caregiver,
      'status': status,
      'metric': metric,
      'color': color.toARGB32(),
      'icon': iconToKey(icon),
      'emergencyPhone': emergencyPhone,
      'contactNumber': emergencyPhone,
      'email': email,
      'phone': phone,
      'linkedUserId': linkedUserId,
      'accessStatus': accessStatus,
      'hasTrackerBand': hasTrackerBand,
      'trackerBandModel': trackerBandModel,
      'batteryLevel': batteryLevel,
      'lastSyncTime': lastSyncTime,
      'stepsToday': stepsToday,
      'stepGoal': stepGoal,
      'sleepHours': sleepHours,
      'mood': mood,
      'waterCups': waterCups,
      'todaySymptoms': todaySymptoms,
      'mealsChecked': mealsChecked,
    };
  }

  FamilyMemberModel copyWith({
    String? id,
    String? name,
    String? relation,
    int? age,
    String? bloodType,
    String? condition,
    List<String>? allergies,
    String? caregiver,
    String? status,
    String? metric,
    Color? color,
    IconData? icon,
    String? emergencyPhone,
    String? contactNumber,
    String? email,
    String? phone,
    String? linkedUserId,
    String? accessStatus,
    bool? hasTrackerBand,
    String? trackerBandModel,
    int? batteryLevel,
    String? lastSyncTime,
    int? stepsToday,
    int? stepGoal,
    String? sleepHours,
    String? mood,
    int? waterCups,
    List<String>? todaySymptoms,
    Map<String, bool>? mealsChecked,
  }) {
    return FamilyMemberModel(
      id: id ?? this.id,
      name: name ?? this.name,
      relation: relation ?? this.relation,
      age: age ?? this.age,
      bloodType: bloodType ?? this.bloodType,
      condition: condition ?? this.condition,
      allergies: allergies ?? this.allergies,
      caregiver: caregiver ?? this.caregiver,
      status: status ?? this.status,
      metric: metric ?? this.metric,
      color: color ?? this.color,
      icon: icon ?? this.icon,
      emergencyPhone: contactNumber ?? emergencyPhone ?? this.emergencyPhone,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      linkedUserId: linkedUserId ?? this.linkedUserId,
      accessStatus: accessStatus ?? this.accessStatus,
      hasTrackerBand: hasTrackerBand ?? this.hasTrackerBand,
      trackerBandModel: trackerBandModel ?? this.trackerBandModel,
      batteryLevel: batteryLevel ?? this.batteryLevel,
      lastSyncTime: lastSyncTime ?? this.lastSyncTime,
      stepsToday: stepsToday ?? this.stepsToday,
      stepGoal: stepGoal ?? this.stepGoal,
      sleepHours: sleepHours ?? this.sleepHours,
      mood: mood ?? this.mood,
      waterCups: waterCups ?? this.waterCups,
      todaySymptoms: todaySymptoms ?? this.todaySymptoms,
      mealsChecked: mealsChecked ?? this.mealsChecked,
    );
  }
}
