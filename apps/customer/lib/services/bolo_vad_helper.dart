import 'dart:typed_data';

enum BoloVadEvent { none, speechStart, utteranceReady, silenceTimeout }

/// Silent energy/VAD turn detector operating on 16kHz 16-bit mono PCM frames
/// from Android `VOICE_COMMUNICATION` AudioRecord (zero OS start/stop beeps).
/// Trims leading and trailing dead air before WAV encoding to reduce upload bytes and latency.
class BoloVadDetector {
  BoloVadDetector({
    this.trailingSilenceMs = 1000,
    this.silenceTimeoutMs = 25000,
    this.minSpeechMs = 250,
    this.maxUtteranceMs = 14000,
  });

  final int trailingSilenceMs;
  final int silenceTimeoutMs;
  final int minSpeechMs;
  final int maxUtteranceMs;

  final List<({Uint8List pcm, double rms})> _frames =
      <({Uint8List pcm, double rms})>[];
  double _noiseFloor = 0.03;
  int _calibrationFrames = 0;
  bool _inSpeech = false;
  int _speechMs = 0;
  int _silenceMs = 0;
  int _idleSinceSpeechMs = 0;
  double _peakRms = 0.0;

  bool get isSpeakingNow => _inSpeech;
  double get currentNoiseFloor => _noiseFloor;
  double get currentThreshold => (_noiseFloor * 2.2).clamp(0.06, 0.22);

  void reset({bool keepNoiseFloor = true}) {
    _frames.clear();
    _inSpeech = false;
    _speechMs = 0;
    _silenceMs = 0;
    _idleSinceSpeechMs = 0;
    _peakRms = 0.0;
    if (!keepNoiseFloor) {
      _noiseFloor = 0.03;
      _calibrationFrames = 0;
    }
  }

  /// Processes one PCM frame (~100 ms) and returns any turn transition event.
  BoloVadEvent addFrame(Uint8List pcm, double normalizedRms, {int frameMs = 100}) {
    if (_calibrationFrames < 3 && !_inSpeech) {
      _noiseFloor = ((_noiseFloor * _calibrationFrames) + normalizedRms.clamp(0.01, 0.25)) /
          (_calibrationFrames + 1);
      _calibrationFrames++;
    }
    final threshold = (_noiseFloor * 2.2).clamp(0.06, 0.22);
    final isVoice = normalizedRms >= threshold;

    if (!_inSpeech) {
      if (isVoice) {
        _inSpeech = true;
        _silenceMs = 0;
        _idleSinceSpeechMs = 0;
        _speechMs = frameMs;
        _peakRms = normalizedRms;
        _frames.add((pcm: Uint8List.fromList(pcm), rms: normalizedRms));
        return BoloVadEvent.speechStart;
      }
      _idleSinceSpeechMs += frameMs;
      // Gently track slowly drifting ambient room noise while idle
      _noiseFloor = (_noiseFloor * 0.96) + (normalizedRms.clamp(0.01, 0.18) * 0.04);
      if (_idleSinceSpeechMs >= silenceTimeoutMs) {
        _idleSinceSpeechMs = 0;
        return BoloVadEvent.silenceTimeout;
      }
      return BoloVadEvent.none;
    }

    _frames.add((pcm: Uint8List.fromList(pcm), rms: normalizedRms));
    _speechMs += frameMs;
    if (normalizedRms > _peakRms) _peakRms = normalizedRms;
    if (isVoice) {
      _silenceMs = 0;
    } else {
      _silenceMs += frameMs;
    }

    if ((_silenceMs >= trailingSilenceMs && _speechMs >= minSpeechMs) ||
        _speechMs >= maxUtteranceMs) {
      return BoloVadEvent.utteranceReady;
    }
    return BoloVadEvent.none;
  }

  /// Trims leading/trailing dead air while preserving 1 frame (~100 ms) of natural padding
  /// on both sides so initial/final consonants are never clipped.
  Uint8List _trimDeadAirPcm() {
    if (_frames.isEmpty) return Uint8List(0);
    final trimThresh = (currentThreshold * 0.55).clamp(0.025, 0.12);
    int start = 0;
    while (start < _frames.length && _frames[start].rms < trimThresh) {
      start++;
    }
    int end = _frames.length - 1;
    while (end > start && _frames[end].rms < trimThresh) {
      end--;
    }
    if (start >= _frames.length) {
      // Fallback: keep everything if no frame crossed trimThresh
      start = 0;
      end = _frames.length - 1;
    } else {
      start = (start - 1).clamp(0, _frames.length - 1);
      end = (end + 1).clamp(start, _frames.length - 1);
    }
    int totalLen = 0;
    for (int i = start; i <= end; i++) {
      totalLen += _frames[i].pcm.length;
    }
    final out = Uint8List(totalLen);
    int offset = 0;
    for (int i = start; i <= end; i++) {
      final chunk = _frames[i].pcm;
      out.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }
    return out;
  }

  /// Returns a trimmed RIFF/WAV byte buffer, active spoken duration, and peak RMS, then resets.
  ({Uint8List wavBytes, int activeSeconds, double peakRms}) takeWavAndReset() {
    final raw = _trimDeadAirPcm();
    final trimmedMs = (raw.length / 32.0).round(); // 16kHz * 2 bytes = 32 bytes/ms
    final secs = (trimmedMs / 1000.0).ceil().clamp(1, 30);
    final peak = _peakRms;
    reset();
    return (wavBytes: pcm16kMonoToWav(raw), activeSeconds: secs, peakRms: peak);
  }

  static Uint8List pcm16kMonoToWav(Uint8List pcm, {int sampleRate = 16000}) {
    final dataLen = pcm.length;
    final byteRate = sampleRate * 2;
    final header = ByteData(44);
    // "RIFF"
    header.setUint8(0, 0x52);
    header.setUint8(1, 0x49);
    header.setUint8(2, 0x46);
    header.setUint8(3, 0x46);
    header.setUint32(4, 36 + dataLen, Endian.little);
    // "WAVE"
    header.setUint8(8, 0x57);
    header.setUint8(9, 0x41);
    header.setUint8(10, 0x56);
    header.setUint8(11, 0x45);
    // "fmt "
    header.setUint8(12, 0x66);
    header.setUint8(13, 0x6D);
    header.setUint8(14, 0x74);
    header.setUint8(15, 0x20);
    header.setUint32(16, 16, Endian.little); // PCM chunk size
    header.setUint16(20, 1, Endian.little); // AudioFormat = 1 (PCM)
    header.setUint16(22, 1, Endian.little); // Mono
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, 2, Endian.little); // BlockAlign
    header.setUint16(34, 16, Endian.little); // BitsPerSample
    // "data"
    header.setUint8(36, 0x64);
    header.setUint8(37, 0x61);
    header.setUint8(38, 0x74);
    header.setUint8(39, 0x61);
    header.setUint32(40, dataLen, Endian.little);

    final out = Uint8List(44 + dataLen);
    out.setRange(0, 44, header.buffer.asUint8List());
    out.setRange(44, 44 + dataLen, pcm);
    return out;
  }
}
