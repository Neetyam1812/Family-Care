import 'dart:async';
import 'dart:io' show Platform;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart' show VoidCallback, debugPrint, kIsWeb;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:vibration/vibration.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:familycare/features/medicines/data/models/medicine_model.dart';
import 'package:familycare/features/settings/data/services/settings_service.dart';
import 'package:familycare/services/language_service.dart';

class MedicineAlarmService {
  static AudioPlayer? _player;
  static FlutterTts? _tts;
  static Timer? _autoTimeoutTimer;
  static bool _isRinging = false;
  static int _sessionToken = 0;

  static bool get isRinging => _isRinging;

  static bool get _isFlutterTest =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  static String _ttsLocaleForLanguage(String langCode) {
    switch (langCode.trim().toLowerCase()) {
      case 'hi':
        return 'hi-IN';
      case 'gu':
        return 'gu-IN';
      case 'en':
      default:
        return 'en-IN';
    }
  }

  static String _expandUnitsForSpeech(String raw) {
    return raw
        .replaceAll('½', 'half')
        .replaceAll(RegExp(r'\bmg\b', caseSensitive: false), 'milligrams')
        .replaceAll(RegExp(r'\bml\b', caseSensitive: false), 'millilitres')
        .trim();
  }

  static String _localizeFoodForSpeech(String instructions, String lang) {
    final lower = instructions.toLowerCase();
    if (lang == 'hi') {
      if (lower.contains('before')) return 'खाने से पहले';
      if (lower.contains('after')) return 'खाने के बाद';
      return 'किसी भी समय';
    }
    if (lang == 'gu') {
      if (lower.contains('before')) return 'જમ્યા પહેલાં';
      if (lower.contains('after')) return 'જમ્યા પછી';
      return 'કોઈપણ સમયે';
    }
    if (lower.contains('before')) return 'before food';
    if (lower.contains('after')) return 'after food';
    if (lower.contains('any')) return 'any time';
    return instructions.trim().isEmpty ? 'as directed' : instructions.trim();
  }

  static String buildSpokenMessageForGroup(
    List<MedicineModel> meds, {
    String? forceLanguageCode,
  }) {
    if (meds.isEmpty) {
      return 'It is time to take your medicine.';
    }
    final lang = (forceLanguageCode ?? LanguageService.currentLanguage)
        .trim()
        .toLowerCase();
    final effectiveLang = (lang == 'hi' || lang == 'gu') ? lang : 'en';
    final forWhom = meds.first.forWhom.trim().isEmpty
        ? 'Family Member'
        : meds.first.forWhom.trim();

    String intro;
    if (effectiveLang == 'hi') {
      intro = '$forWhom, आपकी दवा लेने का समय हो गया है।';
    } else if (effectiveLang == 'gu') {
      intro = '$forWhom, તમારી દવા લેવાનો સમય થઈ ગયો છે.';
    } else {
      intro = '$forWhom, it is time for your medicines.';
    }

    final parts = <String>[intro];
    for (final med in meds) {
      final dose = _expandUnitsForSpeech(med.dosage);
      final food = _localizeFoodForSpeech(med.instructions, effectiveLang);
      if (effectiveLang == 'hi') {
        parts.add('${med.name}, $dose, $food।');
      } else if (effectiveLang == 'gu') {
        parts.add('${med.name}, $dose, $food.');
      } else {
        parts.add('${med.name}, $dose, $food.');
      }
    }

    final firstWithEnd = meds.where(
      (m) => m.endDate != null && m.currentDay != null && m.totalDays != null,
    );
    if (firstWithEnd.isNotEmpty) {
      final m = firstWithEnd.first;
      if (effectiveLang == 'en') {
        parts.add('Day ${m.currentDay} of ${m.totalDays}.');
      }
    }
    return parts.join(' ');
  }

  static Future<void> startRinging(
    List<MedicineModel> meds, {
    VoidCallback? onAutoSnooze,
  }) async {
    if (_isFlutterTest) return;
    if (!SettingsService.medicineAlarmsEnabled) return;

    await stopRinging();
    _isRinging = true;
    final token = ++_sessionToken;

    try {
      await WakelockPlus.enable();
    } catch (e) {
      debugPrint('MedicineAlarmService: wakelock enable error: $e');
    }

    await _initPlayer();
    _startRepeatingVibration();
    final ttsSetup = await _setupTts(meds);

    _autoTimeoutTimer?.cancel();
    _autoTimeoutTimer = Timer(const Duration(minutes: 3), () async {
      if (!_isRinging || _sessionToken != token) return;
      await stopRinging();
      onAutoSnooze?.call();
    });

    unawaited(_runSequentialAlarmLoop(token, ttsSetup.message));
  }

  static Future<void> _initPlayer() async {
    try {
      await _player?.dispose();
      _player = AudioPlayer();
      await _player!.setAudioContext(
        AudioContext(
          android: const AudioContextAndroid(
            isSpeakerphoneOn: true,
            stayAwake: true,
            contentType: AndroidContentType.sonification,
            usageType: AndroidUsageType.alarm,
            audioFocus: AndroidAudioFocus.gainTransientMayDuck,
          ),
          iOS: AudioContextIOS(
            category: AVAudioSessionCategory.playback,
            options: const {AVAudioSessionOptions.mixWithOthers},
          ),
        ),
      );
      await _player!.setReleaseMode(ReleaseMode.stop);
    } catch (e) {
      debugPrint('MedicineAlarmService: audio player init error: $e');
    }
  }

  static Future<void> _playRingOnce(double volume) async {
    if (_player == null) return;
    final clamped = volume.clamp(0.0, 1.0);
    try {
      await _player!.setVolume(clamped);
      await _player!.play(AssetSource('audio/medicine_alarm.mp3'));
    } catch (e) {
      debugPrint('MedicineAlarmService: medicine_alarm.mp3 fallback ($e)');
      try {
        await _player!.setVolume((clamped * 0.5).clamp(0.0, 0.5));
        await _player!.play(AssetSource('audio/emergency_siren.wav'));
      } catch (e2) {
        debugPrint('MedicineAlarmService: fallback siren error: $e2');
      }
    }
  }

  static void _startRepeatingVibration() {
    try {
      Vibration.hasVibrator().then((hasVib) {
        if (hasVib == true && _isRinging) {
          Vibration.vibrate(pattern: [0, 700, 300, 700, 300], repeat: 0);
        }
      });
    } catch (e) {
      debugPrint('MedicineAlarmService: vibration start error: $e');
    }
  }

  static Future<({String message})> _setupTts(List<MedicineModel> meds) async {
    String spokenMessage = buildSpokenMessageForGroup(meds, forceLanguageCode: 'en');
    try {
      _tts = FlutterTts();
      await _tts!.awaitSpeakCompletion(true);

      if (!kIsWeb && Platform.isAndroid) {
        try {
          final engines = await _tts!.getEngines;
          if (engines is List && engines.contains('com.google.android.tts')) {
            await _tts!.setEngine('com.google.android.tts');
          }
        } catch (e) {
          debugPrint('MedicineAlarmService: getEngines error: $e');
        }
        try {
          await _tts!.setQueueMode(0);
        } catch (e) {
          debugPrint('MedicineAlarmService: setQueueMode error: $e');
        }
      } else if (!kIsWeb && Platform.isIOS) {
        try {
          await _tts!.setSharedInstance(true);
          await _tts!.setIosAudioCategory(
            IosTextToSpeechAudioCategory.playback,
            [
              IosTextToSpeechAudioCategoryOptions.duckOthers,
              IosTextToSpeechAudioCategoryOptions.mixWithOthers,
            ],
          );
        } catch (e) {
          debugPrint('MedicineAlarmService: iOS TTS category error: $e');
        }
      }

      final appLang = LanguageService.currentLanguage.trim().toLowerCase();
      final desiredLocale = _ttsLocaleForLanguage(appLang);
      var activeLocale = 'en-IN';
      var activeLangCode = 'en';

      try {
        final available = await _tts!.isLanguageAvailable(desiredLocale);
        if (available == true) {
          activeLocale = desiredLocale;
          activeLangCode = appLang;
        } else {
          // Fallback BOTH voice and text to English if Hindi/Gujarati voice not installed
          activeLocale = 'en-IN';
          activeLangCode = 'en';
        }
      } catch (_) {
        activeLocale = 'en-IN';
        activeLangCode = 'en';
      }

      await _tts!.setLanguage(activeLocale);
      await _tts!.setSpeechRate(0.45);
      await _tts!.setPitch(1.0);
      await _tts!.setVolume(1.0);

      _tts!.setCompletionHandler(() {});
      _tts!.setErrorHandler((msg) {
        debugPrint('MedicineAlarmService: TTS error handler: $msg');
      });

      spokenMessage = buildSpokenMessageForGroup(
        meds,
        forceLanguageCode: activeLangCode,
      );
    } catch (e) {
      debugPrint('MedicineAlarmService: TTS setup error: $e');
    }
    return (message: spokenMessage);
  }

  static Future<void> _runSequentialAlarmLoop(int token, String message) async {
    int ringIndex = 0;
    while (_isRinging && _sessionToken == token) {
      final volume = (0.6 + (ringIndex.clamp(0, 2) * 0.2)).clamp(0.6, 1.0);
      ringIndex++;

      // 1. RING phase (5 seconds)
      await _playRingOnce(volume);
      await Future.delayed(const Duration(seconds: 5));
      if (!_isRinging || _sessionToken != token) break;

      // 2. Fully STOP audio player and wait 400 ms before speaking
      try {
        await _player?.stop();
      } catch (e) {
        debugPrint('MedicineAlarmService: player stop error: $e');
      }
      await Future.delayed(const Duration(milliseconds: 400));
      if (!_isRinging || _sessionToken != token) break;

      // 3. SPEAK phase (never overlapping with ring audio)
      try {
        await _tts
            ?.speak(message)
            .timeout(const Duration(seconds: 12), onTimeout: () => 0);
      } catch (e) {
        debugPrint('MedicineAlarmService: TTS speak error: $e');
      }
      if (!_isRinging || _sessionToken != token) break;

      // 4. Pause 1.5 seconds before next ring
      await Future.delayed(const Duration(milliseconds: 1500));
    }
  }

  static Future<void> stopRinging() async {
    _isRinging = false;
    _sessionToken++;

    _autoTimeoutTimer?.cancel();
    _autoTimeoutTimer = null;

    try {
      await _tts?.stop();
    } catch (e) {
      debugPrint('MedicineAlarmService: TTS stop error: $e');
    }

    try {
      await _player?.stop();
      await _player?.dispose();
      _player = null;
    } catch (e) {
      debugPrint('MedicineAlarmService: audio stop error: $e');
    }

    if (!_isFlutterTest) {
      try {
        await Vibration.cancel();
      } catch (e) {
        debugPrint('MedicineAlarmService: vibration cancel error: $e');
      }
      try {
        await WakelockPlus.disable();
      } catch (e) {
        debugPrint('MedicineAlarmService: wakelock disable error: $e');
      }
    }
  }
}
