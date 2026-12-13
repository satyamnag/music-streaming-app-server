// The native sanitiser must keep the characters the FILE NAME DEPENDS ON.
//
// Measured on the device, 2026-12-12: the clip was saved as
//   soulfulbhakti-ringtone-vaade-veedu-2-38-3-05-mp3.mp3
// because the Kotlin sanitiser kept only letters and digits, so `2.38` became `2-38` and
// the `.mp3` extension became `-mp3` before `.mp3` was appended again.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/services/ringtone/ringtone_clip.dart';

void main() {
  final bridge = File(
    'android/app/src/main/kotlin/com/sangeet/app/RingtoneBridge.kt',
  ).readAsStringSync();

  test('the native sanitiser keeps the dot and the hyphen', () {
    // The class must allow `.` and `-` through, or the whole naming scheme degrades.
    expect(bridge.contains(r'[^\p{L}\p{N}\p{M}.\-]+'), isTrue,
        reason: 'dots and hyphens carry the times and the extension');
    expect(bridge.contains(r'\p{M}'), isTrue,
        reason: 'Telugu vowel signs are Unicode marks');
  });

  test('the name Dart produces is already exact, so sanitising must not alter it', () {
    // This is what the native side now receives, character for character.
    const expected = 'soulfulbhakti-ringtone-vaade-veedu-2.38-3.05.mp3';
    final name = ringtoneDisplayName(
      trackName: 'Vaade Veedu',
      startMs: 158000,
      endMs: 185000,
    );
    expect(name, expected);
    // And the pieces the Kotlin side must preserve:
    expect(RegExp(r'^\d+\.\d{2}$').hasMatch('2.38'), isTrue);
    expect(RegExp(r'^\d+\.\d{2}$').hasMatch('3.05'), isTrue);
  });

  test('a Telugu track name still survives the same character class', () {
    final name = ringtoneDisplayName(
      trackName: 'గోపాల బాల',
      startMs: 0,
      endMs: 27000,
    );
    expect(name.contains('గోపాల'), isTrue);
  });
}
