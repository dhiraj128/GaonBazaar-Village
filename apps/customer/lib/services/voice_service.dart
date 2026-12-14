import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

class VoiceService {
  static final VoiceService instance = VoiceService._internal();
  VoiceService._internal();

  static const MethodChannel _ttsChannel = MethodChannel('com.gaonbazaar.customer/tts');
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _isInitialized = false;
  bool _isStarting = false;
  int _activeSessionId = 0;
  String _latestTranscript = '';
  bool _finalDelivered = false;
  String? _lastError;

  void Function(String text, bool isFinal)? _activeOnResult;
  void Function(String status)? _activeOnStatus;
  void Function(String error)? _activeOnError;

  bool get isListening => _speech.isListening;
  bool get isInitialized => _isInitialized;
  String get lastTranscript => _latestTranscript;
  String? get lastError => _lastError;

  Future<bool> initialize() async {
    if (_isInitialized) return true;
    try {
      _isInitialized = await _speech.initialize(
        onStatus: _handleStatus,
        onError: _handleError,
      );
      if (!_isInitialized) {
        _lastError = 'speech_unavailable';
      }
      return _isInitialized;
    } catch (e) {
      _lastError = e.toString();
      _isInitialized = false;
      return false;
    }
  }

  Future<String?> _resolveLocaleId(String preferredLocale) async {
    try {
      final locales = await _speech.locales();
      if (locales.isEmpty) return preferredLocale;
      final normalizedPref = preferredLocale.toLowerCase().replaceAll('-', '_');
      for (final loc in locales) {
        if (loc.localeId.toLowerCase().replaceAll('-', '_') == normalizedPref) {
          return loc.localeId;
        }
      }
      final langPrefix = normalizedPref.split('_').first;
      for (final loc in locales) {
        if (loc.localeId.toLowerCase().startsWith(langPrefix)) {
          return loc.localeId;
        }
      }
      final system = await _speech.systemLocale();
      return system?.localeId ?? preferredLocale;
    } catch (_) {
      return preferredLocale;
    }
  }

  void _handleStatus(String status) {
    _activeOnStatus?.call(status);
    if ((status == 'done' || status == 'notListening') && !_finalDelivered) {
      final trimmed = _latestTranscript.trim();
      if (trimmed.isNotEmpty) {
        _finalDelivered = true;
        _activeOnResult?.call(trimmed, true);
      }
    }
  }

  void _handleError(SpeechRecognitionError error) {
    _lastError = error.errorMsg;
    if (!_finalDelivered && _latestTranscript.trim().isNotEmpty) {
      _finalDelivered = true;
      _activeOnResult?.call(_latestTranscript.trim(), true);
      return;
    }
    if (_latestTranscript.trim().isEmpty) {
      _activeOnError?.call(error.errorMsg);
    }
  }

  /// Translates low-level SpeechRecognizer engine codes into clear, localized user prompts.
  static String formatFriendlySpeechError(String rawError, {required bool isHi}) {
    final lower = rawError.toLowerCase();
    if (lower.contains('permission') || lower.contains('audio') || lower.contains('not_allowed')) {
      return isHi
          ? 'आवाज़ से खरीदारी के लिए माइक्रोफ़ोन अनुमति आवश्यक है। कृपया सेटिंग्स में अनुमति दें या नीचे लिखें।'
          : 'Microphone permission is required for voice shopping. Please allow access in Settings or type below.';
    }
    if (lower.contains('no_match') ||
        lower.contains('no match') ||
        lower.contains('timeout') ||
        lower.contains('speech_timeout') ||
        lower.contains('client')) {
      return isHi
          ? 'मैं आपकी बात स्पष्ट रूप से नहीं सुन पाया। कृपया दोबारा बोलें।'
          : "I couldn't hear that clearly. Please try again.";
    }
    if (lower.contains('network') || lower.contains('unavailable') || lower.contains('server')) {
      return isHi
          ? 'वॉइस सेवा अभी उपलब्ध नहीं है। कृपया दोबारा बोलें या नीचे लिखें।'
          : 'Voice recognition is temporarily unavailable. Please try again or type your items below.';
    }
    return isHi
        ? 'मैं आपकी बात स्पष्ट रूप से नहीं सुन पाया। कृपया दोबारा बोलें।'
        : "I couldn't hear that clearly. Please try again.";
  }

  Future<void> speak(String text, {bool isHindi = false, String voiceGender = 'female'}) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    try {
      await _ttsChannel.invokeMethod('speak', {
        'text': clean,
        'isHindi': isHindi,
        'voiceGender': voiceGender,
      });
    } catch (_) {
      // Safe no-op in headless widget tests or unsupported platforms
    }
  }

  Future<void> stopSpeaking() async {
    try {
      await _ttsChannel.invokeMethod('stop');
    } catch (_) {
      // Safe no-op
    }
  }

  Future<bool> startListening({
    required Function(String text, bool isFinal) onResult,
    String localeId = 'hi_IN',
    void Function(String status)? onStatus,
    void Function(String error)? onError,
    stt.ListenMode listenMode = stt.ListenMode.search,
    Duration listenFor = const Duration(seconds: 30),
    Duration pauseFor = const Duration(seconds: 4),
  }) async {
    if (_isStarting) return false;
    _isStarting = true;
    try {
      await stopSpeaking();
      _activeSessionId += 1;
      final sessionId = _activeSessionId;

      _activeOnResult = null;
      _activeOnStatus = null;
      _activeOnError = null;
      _latestTranscript = '';
      _finalDelivered = false;
      _lastError = null;

      if (_speech.isListening) {
        try {
          await _speech.stop();
          await Future.delayed(const Duration(milliseconds: 120));
        } catch (_) {}
      }

      if (sessionId != _activeSessionId) return false;

      final available = await initialize();
      if (!available) {
        onError?.call(_lastError ?? 'microphone_permission_or_speech_unavailable');
        return false;
      }

      if (sessionId != _activeSessionId) return false;

      _activeOnResult = onResult;
      _activeOnStatus = onStatus;
      _activeOnError = onError;

      final resolvedLocale = await _resolveLocaleId(localeId);
      if (sessionId != _activeSessionId) return false;

      await _speech.listen(
        onResult: (SpeechRecognitionResult result) {
          if (sessionId != _activeSessionId) return;
          final recognized = result.recognizedWords.trim();
          if (recognized.isNotEmpty) {
            _latestTranscript = recognized;
          }
          if (result.finalResult) {
            _finalDelivered = true;
          }
          _activeOnResult?.call(
            recognized.isNotEmpty ? recognized : _latestTranscript,
            result.finalResult,
          );
        },
        listenOptions: stt.SpeechListenOptions(
          listenMode: listenMode,
          partialResults: true,
          cancelOnError: false,
          localeId: resolvedLocale,
          listenFor: listenFor,
          pauseFor: pauseFor,
        ),
      );
      return true;
    } catch (e) {
      debugPrint('VoiceService startListening error: $e');
      _lastError = e.toString();
      onError?.call(e.toString());
      return false;
    } finally {
      _isStarting = false;
    }
  }

  Future<String> stopListening() async {
    _activeSessionId += 1;
    final captured = _latestTranscript.trim();
    try {
      if (_speech.isListening) {
        await _speech.stop();
      }
    } catch (_) {}
    if (!_finalDelivered && captured.isNotEmpty) {
      _finalDelivered = true;
      _activeOnResult?.call(captured, true);
    }
    _activeOnResult = null;
    _activeOnStatus = null;
    _activeOnError = null;
    return captured;
  }

  Future<void> cancelListening() async {
    _activeSessionId += 1;
    _activeOnResult = null;
    _activeOnStatus = null;
    _activeOnError = null;
    _latestTranscript = '';
    _finalDelivered = true;
    try {
      if (_speech.isListening) {
        await _speech.cancel();
      }
    } catch (_) {}
  }
}
