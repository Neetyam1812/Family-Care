import 'dart:io';
import 'dart:ui' show Rect;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

/// Represents parsed metadata from an image of a medicine container or prescription.
class MedicineScanResult {
  final String rawText;
  final String medicineName;
  final String strength;
  final String? form;
  final String? expiry;
  final String? instructions;
  final double confidence;
  final List<String> candidateNames;

  const MedicineScanResult({
    this.rawText = '',
    this.medicineName = '',
    this.strength = '',
    this.form,
    this.expiry,
    this.instructions,
    this.confidence = 0.0,
    this.candidateNames = const [],
  });

  factory MedicineScanResult.empty() => const MedicineScanResult();

  bool get isEmpty =>
      medicineName.isEmpty && strength.isEmpty && rawText.isEmpty;
  bool get isNotEmpty => !isEmpty;
}

/// Static service that performs OCR and text parsing on medicine packaging and prescriptions.
class MedicineScanService {
  static TextRecognizer? _recognizer;

  static TextRecognizer _getRecognizer() {
    return _recognizer ??= TextRecognizer(script: TextRecognitionScript.latin);
  }

  /// Scans an image file of medicine packaging, bottle, or prescription slip using on-device ML Kit OCR.
  static Future<MedicineScanResult> scanImage(File image) async {
    return _performOnDeviceOcr(image);
  }

  /// On-device OCR using Google ML Kit Text Recognition with Latin script.
  static Future<MedicineScanResult> _performOnDeviceOcr(File image) async {
    try {
      final textRecognizer = _getRecognizer();
      final inputImage = InputImage.fromFile(image);
      final RecognizedText recognizedText = await textRecognizer.processImage(
        inputImage,
      );

      final rawText = recognizedText.text;
      if (rawText.trim().isEmpty) {
        return MedicineScanResult.empty();
      }

      return _parseRecognizedText(recognizedText);
    } catch (_) {
      // Reset recognizer in case native instance was invalidated
      try {
        await _recognizer?.close();
      } catch (_) {}
      _recognizer = null;
      return MedicineScanResult.empty();
    }
  }

  /// Parses text blocks and lines into structured medicine fields.
  static MedicineScanResult _parseRecognizedText(
    RecognizedText recognizedText,
  ) {
    final rawText = recognizedText.text;

    // Collect all lines with bounding box info
    final List<OcrLineCandidate> lineCandidates = [];

    for (final block in recognizedText.blocks) {
      for (final line in block.lines) {
        final text = line.text.trim();
        if (text.isNotEmpty) {
          lineCandidates.add(
            OcrLineCandidate(text: text, rect: line.boundingBox),
          );
        }
      }
    }

    return parseLineCandidates(rawText, lineCandidates);
  }

  @visibleForTesting
  static MedicineScanResult parseLineCandidates(
    String rawText,
    List<OcrLineCandidate> lineCandidates,
  ) {
    if (rawText.trim().isEmpty && lineCandidates.isEmpty) {
      return MedicineScanResult.empty();
    }

    // 1. Extract Dosage Form & Expiry & Instructions
    final form = _extractForm(rawText);
    final expiry = _extractExpiry(rawText);
    final instructions = _extractInstructions(rawText);

    // 2. Extract Medicine Name Candidates first so we can prioritize strength near the main title
    final candidates = _extractNameCandidates(
      lineCandidates,
      form: form,
    );
    final medicineName = candidates.isNotEmpty ? candidates.first : '';
    final alternativeCandidates = candidates.length > 1
        ? candidates.sublist(1).take(4).toList()
        : <String>[];

    // 3. Extract Strength / Dosage (prefer strength on/near the winning candidate line)
    var strength = '';
    if (medicineName.isNotEmpty) {
      final lowerMed = medicineName.toLowerCase();
      for (int i = 0; i < lineCandidates.length; i++) {
        if (lineCandidates[i].text.toLowerCase().contains(lowerMed)) {
          strength = _extractStrength(lineCandidates[i].text);
          if (strength.isEmpty && i + 1 < lineCandidates.length) {
            strength = _extractStrength(lineCandidates[i + 1].text);
          }
          if (strength.isNotEmpty) break;
        }
      }
    }
    if (strength.isEmpty) {
      strength = _extractStrength(rawText);
    }

    // 4. Calculate simple confidence heuristic (0.0 to 1.0)
    double confidence = 0.0;
    if (medicineName.isNotEmpty) confidence += 0.45;
    if (strength.isNotEmpty) confidence += 0.25;
    if (form != null) confidence += 0.15;
    if (expiry != null) confidence += 0.15;
    confidence = confidence.clamp(0.0, 1.0);

    return MedicineScanResult(
      rawText: rawText,
      medicineName: medicineName,
      strength: strength,
      form: form,
      expiry: expiry,
      instructions: instructions,
      confidence: confidence,
      candidateNames: alternativeCandidates,
    );
  }

  /// Regex pattern matching common pharmaceutical strengths:
  /// Examples: 500mg, 500 mg, 250mg/5ml, 500mg/125mg, 20mcg, 1000 IU, 0.5g, 10ml, 5%
  static final RegExp _strengthRegex = RegExp(
    r'(\d+(?:\.\d+)?\s*(?:mg(?:\s*\/\s*\d*(?:\.\d+)?\s*(?:mg|m[lL]))?|mcg|µg|g|m[lL]|IU|%))\b',
    caseSensitive: false,
  );

  static String _extractStrength(String text) {
    final match = _strengthRegex.firstMatch(text);
    if (match != null) {
      return match.group(1)!.replaceAll(RegExp(r'\s+'), '');
    }
    return '';
  }

  /// Pharmaceutical dosage forms
  static const Map<String, String> _formKeywords = {
    'tablet': 'Tablet',
    'tablets': 'Tablet',
    'tab': 'Tablet',
    'tabs': 'Tablet',
    'capsule': 'Capsule',
    'capsules': 'Capsule',
    'cap': 'Capsule',
    'caps': 'Capsule',
    'syrup': 'Syrup',
    'suspension': 'Suspension',
    'injection': 'Injection',
    'inj': 'Injection',
    'drops': 'Drops',
    'cream': 'Cream',
    'ointment': 'Ointment',
    'solution': 'Solution',
    'inhaler': 'Inhaler',
    'gel': 'Gel',
    'lotion': 'Lotion',
    'powder': 'Powder',
    'sachet': 'Sachet',
  };

  static String? _extractForm(String text) {
    final lower = text.toLowerCase();
    for (final entry in _formKeywords.entries) {
      final reg = RegExp(
        r'\b' + RegExp.escape(entry.key) + r'\b',
        caseSensitive: false,
      );
      if (reg.hasMatch(lower)) {
        return entry.value;
      }
    }
    return null;
  }

  static String? _extractInstructions(String text) {
    final lower = text.toLowerCase();
    final parts = <String>[];

    if (RegExp(r'\b(before\s+(?:food|meal|meals|breakfast|lunch|dinner)|empty\s+stomach)\b')
        .hasMatch(lower)) {
      parts.add('Before food');
    } else if (RegExp(r'\b(after\s+(?:food|meal|meals|breakfast|lunch|dinner)|with\s+(?:food|meal|water))\b')
        .hasMatch(lower)) {
      parts.add('After food');
    }

    if (RegExp(r'\b(at\s+bedtime|bedtime|at\s+night)\b').hasMatch(lower)) {
      parts.add('At bedtime');
    } else if (RegExp(r'\b(twice\s+daily|twice\s+a\s+day|bid|1-0-1)\b')
        .hasMatch(lower)) {
      parts.add('Twice daily');
    } else if (RegExp(r'\b(thrice\s+daily|three\s+times\s+a\s+day|tid|tds|1-1-1)\b')
        .hasMatch(lower)) {
      parts.add('Three times daily');
    } else if (RegExp(r'\b(once\s+daily|once\s+a\s+day)\b').hasMatch(lower)) {
      parts.add('Once daily');
    }

    if (parts.isEmpty) return null;
    return parts.join(' • ');
  }

  /// Expiration date patterns (EXP, EXPIRY, USE BEFORE, etc.)
  static final RegExp _expiryWithPrefixRegex = RegExp(
    r'(?:exp(?:iry|\.|\s*date)?|use\s*before|best\s*before|val(?:\.|\s*date)?)\s*[:.\-]?\s*(\d{1,2}[\/\-](?:\d{4}|\d{2})|\d{1,2}[\/\-]\d{1,2}[\/\-](?:\d{4}|\d{2})|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*[\s\/\-]*(?:\d{4}|\d{2}))',
    caseSensitive: false,
  );

  static final RegExp _standaloneExpiryRegex = RegExp(
    r'\b(0[1-9]|1[0-2])[\/\-](20\d{2}|\d{2})\b',
  );

  static String? _extractExpiry(String text) {
    final prefixMatch = _expiryWithPrefixRegex.firstMatch(text);
    if (prefixMatch != null && prefixMatch.group(1) != null) {
      return prefixMatch.group(1)!.trim();
    }

    final standaloneMatch = _standaloneExpiryRegex.firstMatch(text);
    if (standaloneMatch != null) {
      return standaloneMatch.group(0)!.trim();
    }

    return null;
  }

  /// Words and phrases commonly found on medicine packaging that are NOT medicine names.
  static const Set<String> _blacklistWords = {
    'rx',
    'rx only',
    'prescription',
    'ip',
    'bp',
    'usp',
    'ph',
    'eur',
    'tablet',
    'tablets',
    'capsule',
    'capsules',
    'syrup',
    'suspension',
    'injection',
    'drops',
    'ointment',
    'cream',
    'mg',
    'ml',
    'g',
    'mcg',
    'batch',
    'batch no',
    'b.no',
    'b. no',
    'lot',
    'lot no',
    'mfg',
    'mfg date',
    'mfd',
    'mfg.',
    'mfd.',
    'expiry',
    'exp',
    'exp date',
    'exp.',
    'mrp',
    'm.r.p',
    'rs',
    'inr',
    'price',
    'taxes',
    'incl',
    'each',
    'film coated',
    'film-coated',
    'uncoated',
    'sugar coated',
    'enteric coated',
    'store in',
    'store below',
    'keep out',
    'reach of children',
    'dosage',
    'as directed',
    'by physician',
    'physician',
    'doctor',
    'manufactured',
    'marketed',
    'mkt',
    'mfd by',
    'mkt by',
    'ltd',
    'pvt',
    'inc',
    'pharma',
    'pharmaceuticals',
    'laboratories',
    'warning',
    'caution',
    'schedule h',
    'schedule g',
    'schedule x',
    'net contents',
    'contents',
    'for oral use',
    'shake well',
    'composition',
    'contains',
    'generic',
    'protect from light',
    'protect from moisture',
    'temperature',
  };

  /// Whole-word noise tokens commonly found on medicine packaging that indicate
  /// manufacturer, legal, storage, or pricing lines rather than the medicine name.
  static final RegExp _noiseLineRegex = RegExp(
    r'\b(?:pvt|ltd|inc|pharma|pharmaceuticals|laboratories|labs|manufactured|marketed|mfd|mkt|batch|b\.no|lot|mrp|m\.r\.p|inr|rs|taxes|incl|excipients|colour|color|titanium|dioxide|store|moisture|children|physician|schedule|caution|warning|contains|composition|equivalent|regd|lic|mfg|exp|expiry|best\s+before|use\s+before|www|http|helpline|blister|strip|keep\s+out|protect\s+from|temperature|dosage|directed|doctor|rx\s+only|each\s+film|each\s+uncoated|each\s+hard|for\s+oral|shake\s+well)\b',
    caseSensitive: false,
  );

  /// Extracts candidate names and ranks them based on text height and visual prominence.
  static List<String> _extractNameCandidates(
    List<OcrLineCandidate> lines, {
    required String? form,
  }) {
    final List<MapEntry<String, double>> scoredCandidates = [];
    final seen = <String>{};

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      var candidate = line.text;

      // Clean leading and trailing punctuation and whitespace
      candidate = candidate
          .replaceAll(RegExp(r'^[^a-zA-Z0-9]+|[^a-zA-Z0-9]+$'), '')
          .trim();

      if (candidate.length < 3 || candidate.length > 55) continue;

      final lower = candidate.toLowerCase();

      // Check prefix blacklist
      bool isBlacklisted = false;
      for (final black in _blacklistWords) {
        if (lower == black ||
            lower.startsWith('$black ') ||
            lower.startsWith('$black:') ||
            lower.startsWith('$black-')) {
          isBlacklisted = true;
          break;
        }
      }
      if (isBlacklisted) continue;

      // Filter out manufacturer/legal/pricing lines anywhere in the string
      if (_noiseLineRegex.hasMatch(lower)) continue;

      final hasStrengthOnLine = _strengthRegex.hasMatch(candidate);
      final hasFormOnLine = _extractForm(candidate) != null;

      // Clean out strength / form suffix from line to get the root brand/medicine name
      // e.g. "Amoxicillin 500mg Tablets" -> "Amoxicillin"
      var cleanedName = candidate;
      cleanedName = cleanedName.replaceAll(_strengthRegex, '');
      cleanedName = cleanedName.replaceAll(
        RegExp(
          r'\b(tablets?|capsules?|tabs?|caps?|syrup|oral\s+suspension|suspension|injection|inj|drops?|cream|ointment|gel|lotion|ip|bp|usp)\b',
          caseSensitive: false,
        ),
        '',
      );
      cleanedName = cleanedName
          .replaceAll(RegExp(r'[^a-zA-Z0-9\s\-]'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

      if (cleanedName.length < 3) continue;
      if (RegExp(r'^\d+$').hasMatch(cleanedName)) continue; // Pure numbers

      final normalizedKey = cleanedName.toLowerCase();
      if (seen.contains(normalizedKey)) continue;
      seen.add(normalizedKey);

      // Scoring heuristic:
      // - Bounding box height is the primary signal (prominent packaging title)
      // - Lines paired with strength/form get a strong relevance boost
      // - Small tie-breaker for earlier position
      double score = line.rect.height > 0 ? line.rect.height * 3.0 : 48.0;
      if (hasStrengthOnLine) score *= 1.25;
      if (hasFormOnLine) score *= 1.15;
      score += (lines.length - i) * 0.25;

      // Alphabetic bonus
      final alphaCount = cleanedName.runes
          .where((r) => (r >= 65 && r <= 90) || (r >= 97 && r <= 122))
          .length;
      final alphaRatio = alphaCount / cleanedName.length;
      score *= (0.5 + 0.5 * alphaRatio);

      // Prefer capitalized/title-case names
      scoredCandidates.add(MapEntry(_capitalize(cleanedName), score));
    }

    scoredCandidates.sort((a, b) => b.value.compareTo(a.value));

    return scoredCandidates.map((e) => e.key).toList();
  }

  static String _capitalize(String s) {
    if (s.isEmpty) return s;
    return s
        .split(' ')
        .map((word) {
          if (word.isEmpty) return word;
          return word[0].toUpperCase() +
              (word.length > 1 ? word.substring(1) : '');
        })
        .join(' ');
  }
}

class OcrLineCandidate {
  final String text;
  final Rect rect;

  const OcrLineCandidate({required this.text, required this.rect});
}
