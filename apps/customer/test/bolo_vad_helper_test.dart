import 'dart:typed_data';
import 'package:customer/services/bolo_vad_helper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('BoloVadDetector trims leading/trailing dead air with 1-frame padding and uses 1.2s silence', () {
    final vad = BoloVadDetector();
    expect(vad.trailingSilenceMs, 1200);
    expect(vad.minSpeechMs, 250);

    Uint8List frame(int fill) => Uint8List.fromList(List<int>.filled(3200, fill));
    // Calibrate noise floor
    expect(vad.addFrame(frame(1), 0.01), BoloVadEvent.none);
    expect(vad.addFrame(frame(1), 0.01), BoloVadEvent.none);
    // Start speech + 2 voiced frames + 12 silent frames (1200 ms)
    expect(vad.addFrame(frame(50), 0.30), BoloVadEvent.speechStart);
    expect(vad.addFrame(frame(55), 0.35), BoloVadEvent.none);
    expect(vad.addFrame(frame(50), 0.32), BoloVadEvent.none);
    BoloVadEvent lastEv = BoloVadEvent.none;
    for (int i = 0; i < 12; i++) {
      lastEv = vad.addFrame(frame(1), 0.01);
    }
    expect(lastEv, BoloVadEvent.utteranceReady);

    final out = vad.takeWavAndReset();
    // Raw would be 15 frames * 3200 = 48000 bytes + 44 header.
    // Trimmed keeps 3 voiced + 1 trailing pad frame = 4 frames * 3200 + 44 = 12844 bytes.
    expect(out.wavBytes.length, lessThan(20000));
    expect(out.wavBytes.length, 44 + 4 * 3200);
    expect(out.activeSeconds, 1);
  });

  test('normalizePcm16k boosts quiet speech up to 4x and leaves silence/hiss untouched', () {
    Uint8List makePcm(int amp, {int samples = 1600}) {
      final out = Uint8List(samples * 2);
      final view = ByteData.sublistView(out);
      for (int i = 0; i < samples; i++) {
        view.setInt16(i * 2, i.isEven ? amp : -amp, Endian.little);
      }
      return out;
    }

    // Quiet speech (~0.025 RMS -> boosted, capped at 4x = ~0.10)
    final quiet = makePcm(820);
    final boosted = BoloVadDetector.normalizePcm16k(quiet);
    final boostedFirst = ByteData.sublistView(boosted).getInt16(0, Endian.little).abs();
    expect(boostedFirst, greaterThan(2000));
    expect(boostedFirst, lessThanOrEqualTo(820 * 4 + 2));

    // Near-silence hiss (~0.002 RMS -> untouched, no hiss amplification)
    final hiss = makePcm(65);
    final unchanged = BoloVadDetector.normalizePcm16k(hiss);
    expect(ByteData.sublistView(unchanged).getInt16(0, Endian.little).abs(), 65);

    // Already loud (~0.25 RMS -> untouched)
    final loud = makePcm(8200);
    final loudOut = BoloVadDetector.normalizePcm16k(loud);
    expect(ByteData.sublistView(loudOut).getInt16(0, Endian.little).abs(), 8200);
  });
}
