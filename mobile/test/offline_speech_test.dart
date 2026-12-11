import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sado/core/offline_speech.dart';

void main() {
  test('pcm16ToFloat reads little-endian samples and drops a trailing odd byte', () {
    final samples = pcm16ToFloat(Uint8List.fromList([0x00, 0x80, 0xff, 0x7f, 0x00, 0x00, 0x01]));
    expect(samples, hasLength(3));
    expect(samples[0], -1.0);
    expect(samples[1], closeTo(1.0, 1e-4));
    expect(samples[2], 0.0);
  });

  test('model download size is the sum of the pinned files', () {
    expect(OfflineSpeech.downloadBytes, 28378394);
  });
}
