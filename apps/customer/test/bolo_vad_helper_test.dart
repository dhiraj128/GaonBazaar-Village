import 'dart:typed_data';
import 'package:customer/services/bolo_vad_helper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('BoloVadDetector trims leading/trailing dead air with 1-frame padding and uses 1.0s silence', () {
    final vad = BoloVadDetector();
    expect(vad.trailingSilenceMs, 1000);
    expect(vad.minSpeechMs, 250);

    Uint8List frame(int fill) => Uint8List.fromList(List<int>.filled(3200, fill));
    // Calibrate noise floor
    expect(vad.addFrame(frame(1), 0.01), BoloVadEvent.none);
    expect(vad.addFrame(frame(1), 0.01), BoloVadEvent.none);
    // Start speech + 2 voiced frames + 10 silent frames (1000 ms)
    expect(vad.addFrame(frame(50), 0.30), BoloVadEvent.speechStart);
    expect(vad.addFrame(frame(55), 0.35), BoloVadEvent.none);
    expect(vad.addFrame(frame(50), 0.32), BoloVadEvent.none);
    BoloVadEvent lastEv = BoloVadEvent.none;
    for (int i = 0; i < 10; i++) {
      lastEv = vad.addFrame(frame(1), 0.01);
    }
    expect(lastEv, BoloVadEvent.utteranceReady);

    final out = vad.takeWavAndReset();
    // Raw would be 13 frames * 3200 = 41600 bytes + 44 header.
    // Trimmed keeps 3 voiced + 1 trailing pad frame = 4 frames * 3200 + 44 = 12844 bytes.
    expect(out.wavBytes.length, lessThan(20000));
    expect(out.wavBytes.length, 44 + 4 * 3200);
    expect(out.activeSeconds, 1);
  });
}
