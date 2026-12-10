import 'dart:ui' show Rect;
import 'package:flutter_test/flutter_test.dart';
import 'package:familycare/features/medicines/data/services/medicine_scan_service.dart';

void main() {
  group('MedicineScanService.parseLineCandidates', () {
    test('prefers prominent medicine name over small manufacturer header', () {
      const lines = [
        OcrLineCandidate(
          text: 'Manufactured in India by ABC Pharma Pvt. Ltd.',
          rect: Rect.fromLTWH(0, 0, 300, 12),
        ),
        OcrLineCandidate(
          text: 'Keep out of reach of children',
          rect: Rect.fromLTWH(0, 16, 220, 12),
        ),
        OcrLineCandidate(
          text: 'Paracetamol Tablets IP 500mg',
          rect: Rect.fromLTWH(0, 40, 280, 36),
        ),
        OcrLineCandidate(
          text: 'EXP 11/2027',
          rect: Rect.fromLTWH(0, 84, 120, 14),
        ),
      ];
      final rawText = lines.map((e) => e.text).join('\n');

      final result = MedicineScanService.parseLineCandidates(rawText, lines);

      expect(result.medicineName, 'Paracetamol');
      expect(result.strength, '500mg');
      expect(result.form, 'Tablet');
      expect(result.expiry, '11/2027');
    });

    test('extracts meal and frequency instructions and combination strength', () {
      const lines = [
        OcrLineCandidate(
          text: 'Augmentin 625 Duo',
          rect: Rect.fromLTWH(0, 10, 260, 34),
        ),
        OcrLineCandidate(
          text: 'Amoxicillin 500mg / 125mg Tablets',
          rect: Rect.fromLTWH(0, 50, 260, 18),
        ),
        OcrLineCandidate(
          text: 'Take after food twice daily',
          rect: Rect.fromLTWH(0, 74, 240, 16),
        ),
      ];
      final rawText = lines.map((e) => e.text).join('\n');

      final result = MedicineScanService.parseLineCandidates(rawText, lines);

      expect(result.medicineName, 'Augmentin 625 Duo');
      expect(result.strength, '500mg/125mg');
      expect(result.form, 'Tablet');
      expect(result.instructions, 'After food • Twice daily');
    });

    test('returns empty result for blank input', () {
      final result = MedicineScanService.parseLineCandidates('   ', const []);
      expect(result.isEmpty, isTrue);
    });
  });
}
