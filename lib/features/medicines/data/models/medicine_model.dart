class MedicineModel {
  final String id;
  final String name;
  final String dosage;
  final String time;
  final String slot; // 'Morning', 'Afternoon', 'Evening', 'Night'
  final String forWhom;
  final String? memberId;
  final String instructions;
  bool isTaken;
  final String? takenOn; // yyyy-MM-dd
  final int remainingStock;
  final int totalStock;
  final int colorValue;
  final String pharmacyPhone;
  final String frequencyType; // 'DAILY' | 'WEEKLY' | 'MONTHLY' | 'CUSTOM'
  final String? startDate; // yyyy-MM-dd
  final int? durationDays; // null = ongoing
  final String? endDate; // yyyy-MM-dd
  final List<int> weekDays; // 1=Mon ... 7=Sun
  final int? monthDay; // 1-31
  final int? customIntervalDays;
  final List<String> customDates; // yyyy-MM-dd list

  bool get isLowStock => totalStock > 0 && remainingStock <= 5;

  static String slotForHour(int hour) {
    if (hour >= 5 && hour < 12) return 'Morning';
    if (hour >= 12 && hour < 17) return 'Afternoon';
    if (hour >= 17 && hour < 21) return 'Evening';
    return 'Night';
  }

  static int? _parseHour(String? timeStr) {
    if (timeStr == null || timeStr.trim().isEmpty) return null;
    final trimmed = timeStr.trim();

    // 12-hour format: e.g. "8:00 AM", "01:00 PM", "10:30 PM", "1:00pm"
    final m12 = RegExp(
      r'0?([1-9]|1[0-2]):([0-5]\d)\s*(AM|PM)',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (m12 != null) {
      int hour = int.parse(m12.group(1)!);
      final period = m12.group(3)!.toUpperCase();
      if (period == 'PM' && hour < 12) hour += 12;
      if (period == 'AM' && hour == 12) hour = 0;
      return hour;
    }

    // 24-hour format: e.g. "13:00", "08:30", "21:00"
    final m24 = RegExp(r'\b([01]?\d|2[0-3]):([0-5]\d)\b').firstMatch(trimmed);
    if (m24 != null) {
      return int.parse(m24.group(1)!);
    }

    return null;
  }

  /// Extracts the time inside parentheses, e.g. "Afternoon (01:00 PM)" -> "1:00 PM"
  static String? parseTimeFromLabel(String label) {
    if (label.isEmpty) return null;
    final match = RegExp(r'\((.*?)\)').firstMatch(label);
    if (match != null) {
      final inside = match.group(1)?.trim() ?? '';
      if (inside.isNotEmpty) {
        final timeMatch = RegExp(
          r'^0?([1-9]|1[0-2]):([0-5]\d)\s*(AM|PM)?$',
          caseSensitive: false,
        ).firstMatch(inside);
        if (timeMatch != null) {
          final h = timeMatch.group(1);
          final m = timeMatch.group(2);
          final period = timeMatch.group(3)?.toUpperCase();
          return period != null ? '$h:$m $period' : '$h:$m';
        }
        return inside;
      }
    }
    return null;
  }

  /// Normalizes any slot variant (e.g. 'Morning (08:00 AM)', 'morning', 'before bed', 'lunch')
  /// into canonical slot key: 'Morning', 'Afternoon', 'Evening', or 'Night'.
  static String normalizeSlot(String? raw, {String? time}) {
    if (raw != null && raw.trim().isNotEmpty) {
      final s = raw.trim().toLowerCase();
      if (s.contains('before bed') ||
          s.contains('bedtime') ||
          s.contains('bed')) {
        return 'Night';
      }
      if (s.contains('noon') || s.contains('lunch')) {
        return 'Afternoon';
      }
      if (s.contains('dinner')) {
        return 'Evening';
      }
      if (s.contains('morning')) return 'Morning';
      if (s.contains('afternoon')) return 'Afternoon';
      if (s.contains('evening')) return 'Evening';
      if (s.contains('night')) return 'Night';
    }

    final hourFromTime = _parseHour(time) ?? _parseHour(raw);
    if (hourFromTime != null) {
      return slotForHour(hourFromTime);
    }

    return 'Morning';
  }

  MedicineModel({
    required this.id,
    required this.name,
    required this.dosage,
    required this.time,
    required this.slot,
    required this.forWhom,
    this.memberId,
    required this.instructions,
    this.isTaken = false,
    this.takenOn,
    this.remainingStock = 0,
    this.totalStock = 0,
    this.colorValue = 0xFF2563EB,
    this.pharmacyPhone = '',
    this.frequencyType = 'DAILY',
    this.startDate,
    this.durationDays,
    this.endDate,
    this.weekDays = const [],
    this.monthDay,
    this.customIntervalDays,
    this.customDates = const [],
  });

  static String formatDateOnly(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static DateTime? parseDateOnly(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parsed = DateTime.tryParse(raw.trim());
    if (parsed == null) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  static String? computeEndDate(String? startDateStr, int? durationDays) {
    if (durationDays == null || durationDays <= 0) return null;
    final start = parseDateOnly(startDateStr) ??
        DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
    final end = start.add(Duration(days: durationDays - 1));
    return formatDateOnly(end);
  }

  static List<int> _parseWeekDays(dynamic raw) {
    if (raw is List) {
      return raw
          .map((e) => e is num ? e.toInt() : int.tryParse(e.toString()))
          .whereType<int>()
          .where((n) => n >= 1 && n <= 7)
          .toSet()
          .toList()
        ..sort();
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return raw
          .split(',')
          .map((s) => int.tryParse(s.trim()))
          .whereType<int>()
          .where((n) => n >= 1 && n <= 7)
          .toSet()
          .toList()
        ..sort();
    }
    return const [];
  }

  static List<String> _parseCustomDates(dynamic raw) {
    if (raw is List) {
      return raw.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList();
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return raw.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    }
    return const [];
  }

  bool isDueOn(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    final start = parseDateOnly(startDate);
    final end = parseDateOnly(endDate) ??
        (start != null && durationDays != null && durationDays! > 0
            ? start.add(Duration(days: durationDays! - 1))
            : null);

    if (start != null && day.isBefore(start)) return false;
    if (end != null && day.isAfter(end)) return false;

    final freq = frequencyType.trim().toUpperCase();
    switch (freq) {
      case 'WEEKLY':
        if (weekDays.isEmpty) return true;
        return weekDays.contains(day.weekday);
      case 'MONTHLY':
        final target = monthDay ?? start?.day ?? day.day;
        final daysInMonth = DateTime(day.year, day.month + 1, 0).day;
        final effectiveDay = target > daysInMonth ? daysInMonth : target;
        return day.day == effectiveDay;
      case 'CUSTOM':
        if (customDates.isNotEmpty) {
          return customDates.contains(formatDateOnly(day));
        }
        final interval = (customIntervalDays ?? 1) < 1 ? 1 : (customIntervalDays ?? 1);
        final anchor = start ?? day;
        final diff = day.difference(anchor).inDays;
        return diff >= 0 && diff % interval == 0;
      case 'DAILY':
      default:
        return true;
    }
  }

  bool get isCourseCompleted {
    final end = parseDateOnly(endDate) ??
        (parseDateOnly(startDate) != null && durationDays != null && durationDays! > 0
            ? parseDateOnly(startDate)!.add(Duration(days: durationDays! - 1))
            : null);
    if (end == null) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return today.isAfter(end);
  }

  int? get totalDays {
    final start = parseDateOnly(startDate);
    final end = parseDateOnly(endDate);
    if (durationDays != null && durationDays! > 0) return durationDays;
    if (start != null && end != null && !end.isBefore(start)) {
      return end.difference(start).inDays + 1;
    }
    return null;
  }

  int? get currentDay {
    final total = totalDays;
    if (total == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = parseDateOnly(startDate) ?? today;
    final dayNum = today.difference(start).inDays + 1;
    if (dayNum < 1) return 1;
    if (dayNum > total) return total;
    return dayNum;
  }

  int? get daysLeft {
    final total = totalDays;
    if (total == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = parseDateOnly(startDate) ?? today;
    final end = parseDateOnly(endDate) ?? start.add(Duration(days: total - 1));
    final diff = end.difference(today).inDays;
    if (diff < 0) return 0;
    return diff;
  }

  String get scheduleLabel {
    final freq = frequencyType.trim().toUpperCase();
    final total = totalDays;
    final durationPart = total != null ? '$total days' : 'Ongoing';

    if (freq == 'WEEKLY') {
      const names = ['', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      final daysText = weekDays.isEmpty
          ? 'Every week'
          : weekDays.where((d) => d >= 1 && d <= 7).map((d) => names[d]).join(', ');
      if (total != null && total % 7 == 0) {
        final weeks = total ~/ 7;
        return 'Weekly • $daysText • $weeks ${weeks == 1 ? 'week' : 'weeks'}';
      }
      return 'Weekly • $daysText • $durationPart';
    }

    if (freq == 'MONTHLY') {
      final d = monthDay ?? parseDateOnly(startDate)?.day ?? 1;
      if (total != null && total >= 28) {
        final months = (total / 30).round().clamp(1, 120);
        return 'Monthly • Day $d • $months ${months == 1 ? 'month' : 'months'}';
      }
      return 'Monthly • Day $d • $durationPart';
    }

    if (freq == 'CUSTOM') {
      if (customDates.isNotEmpty) {
        return 'Custom • ${customDates.length} dates';
      }
      final interval = customIntervalDays ?? 2;
      return 'Every $interval days • $durationPart';
    }

    return 'Daily • $durationPart';
  }

  factory MedicineModel.fromJson(Map<String, dynamic> json) {
    final rawSlot = json['slot']?.toString();
    final rawTime = json['time']?.toString() ?? '8:00 AM';
    final parsedTime = parseTimeFromLabel(rawSlot ?? '');
    final resolvedTime = (rawTime == '8:00 AM' || rawTime == '08:00 AM')
        ? (parsedTime ?? rawTime)
        : rawTime;
    final resolvedSlot = normalizeSlot(rawSlot, time: resolvedTime);

    return MedicineModel(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Medication',
      dosage: json['dosage']?.toString() ?? '1 dose',
      time: resolvedTime,
      slot: resolvedSlot,
      forWhom: json['forWhom']?.toString() ?? 'All',
      memberId: json['memberId']?.toString(),
      instructions: json['instructions']?.toString() ?? 'Take with water',
      isTaken: json['isTaken'] == true || json['status'] == 'TAKEN',
      takenOn: json['takenOn']?.toString(),
      remainingStock: json['remainingStock'] is num
          ? (json['remainingStock'] as num).toInt()
          : int.tryParse(json['remainingStock']?.toString() ?? '0') ?? 0,
      totalStock: json['totalStock'] is num
          ? (json['totalStock'] as num).toInt()
          : int.tryParse(json['totalStock']?.toString() ?? '0') ?? 0,
      colorValue: json['colorValue'] is num
          ? (json['colorValue'] as num).toInt()
          : int.tryParse(json['colorValue']?.toString() ?? '0xFF2563EB') ??
                0xFF2563EB,
      pharmacyPhone: json['pharmacyPhone']?.toString() ?? '',
      frequencyType: (json['frequencyType']?.toString() ?? 'DAILY').toUpperCase(),
      startDate: json['startDate']?.toString(),
      durationDays: json['durationDays'] is num
          ? (json['durationDays'] as num).toInt()
          : int.tryParse(json['durationDays']?.toString() ?? ''),
      endDate: json['endDate']?.toString(),
      weekDays: _parseWeekDays(json['weekDays']),
      monthDay: json['monthDay'] is num
          ? (json['monthDay'] as num).toInt()
          : int.tryParse(json['monthDay']?.toString() ?? ''),
      customIntervalDays: json['customIntervalDays'] is num
          ? (json['customIntervalDays'] as num).toInt()
          : int.tryParse(json['customIntervalDays']?.toString() ?? ''),
      customDates: _parseCustomDates(json['customDates']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'dosage': dosage,
      'time': time,
      'slot': normalizeSlot(slot, time: time),
      'forWhom': forWhom,
      'memberId': memberId,
      'instructions': instructions,
      'isTaken': isTaken,
      'takenOn': takenOn,
      'status': isTaken ? 'TAKEN' : 'PENDING',
      'remainingStock': remainingStock,
      'totalStock': totalStock,
      'colorValue': colorValue,
      'pharmacyPhone': pharmacyPhone,
      'frequencyType': frequencyType,
      'startDate': startDate,
      'durationDays': durationDays,
      'endDate': endDate,
      'weekDays': weekDays,
      'monthDay': monthDay,
      'customIntervalDays': customIntervalDays,
      'customDates': customDates,
    };
  }

  MedicineModel copyWith({
    String? id,
    String? name,
    String? dosage,
    String? time,
    String? slot,
    String? forWhom,
    String? memberId,
    String? instructions,
    bool? isTaken,
    String? takenOn,
    int? remainingStock,
    int? totalStock,
    int? colorValue,
    String? pharmacyPhone,
    String? frequencyType,
    String? startDate,
    int? durationDays,
    String? endDate,
    List<int>? weekDays,
    int? monthDay,
    int? customIntervalDays,
    List<String>? customDates,
  }) {
    return MedicineModel(
      id: id ?? this.id,
      name: name ?? this.name,
      dosage: dosage ?? this.dosage,
      time: time ?? this.time,
      slot: slot ?? this.slot,
      forWhom: forWhom ?? this.forWhom,
      memberId: memberId ?? this.memberId,
      instructions: instructions ?? this.instructions,
      isTaken: isTaken ?? this.isTaken,
      takenOn: takenOn ?? this.takenOn,
      remainingStock: remainingStock ?? this.remainingStock,
      totalStock: totalStock ?? this.totalStock,
      colorValue: colorValue ?? this.colorValue,
      pharmacyPhone: pharmacyPhone ?? this.pharmacyPhone,
      frequencyType: frequencyType ?? this.frequencyType,
      startDate: startDate ?? this.startDate,
      durationDays: durationDays ?? this.durationDays,
      endDate: endDate ?? this.endDate,
      weekDays: weekDays ?? this.weekDays,
      monthDay: monthDay ?? this.monthDay,
      customIntervalDays: customIntervalDays ?? this.customIntervalDays,
      customDates: customDates ?? this.customDates,
    );
  }
}
