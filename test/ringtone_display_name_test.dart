// The name the phone's Sounds list shows for a clip (owner, 2026-12-12):
//   soulfulbhakti-ringtone-<trackname>-<from>-<to>.mp3
// trackname = the track name, lower-case, words joined by "-"; from/to = the window.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/services/ringtone/ringtone_clip.dart';

void main() {
  group('the clip is named after the track and the window', () {
    test('the owner format, end to end', () {
      expect(
        ringtoneDisplayName(
          trackName: 'Gopala Baala',
          startMs: 0,
          endMs: 27000,
        ),
        'soulfulbhakti-ringtone-gopala-baala-0.00-0.27.mp3',
      );
    });

    test('the track name is lower-case with hyphens between words', () {
      expect(
        ringtoneDisplayName(
          trackName: 'Darshanamu Neeyara',
          startMs: 92000,
          endMs: 119000,
        ),
        'soulfulbhakti-ringtone-darshanamu-neeyara-1.32-1.59.mp3',
      );
    });

    test('runs of spaces and punctuation collapse to ONE hyphen', () {
      expect(
        ringtoneDisplayName(
          trackName: '  Sri  Rama --- Vaibhavam!!  ',
          startMs: 0,
          endMs: 25000,
        ),
        'soulfulbhakti-ringtone-sri-rama-vaibhavam-0.00-0.25.mp3',
      );
    });

    test('characters that are illegal in a filename never reach it', () {
      final name = ringtoneDisplayName(
        trackName: 'A/B:C*D?E"F<G>H|I\\J',
        startMs: 0,
        endMs: 30000,
      );
      for (final bad in ['/', ':', '*', '?', '"', '<', '>', '|', '\\']) {
        expect(name.contains(bad), isFalse, reason: 'kept "$bad" in $name');
      }
      expect(name, startsWith('soulfulbhakti-ringtone-a-b-c-d-e-f-g-h-i-j-'));
    });

    test('a Telugu title is kept, not stripped', () {
      final name = ringtoneDisplayName(
        trackName: 'గోపాల బాల',
        startMs: 0,
        endMs: 27000,
      );
      expect(name.contains('గోపాల'), isTrue);
      expect(name.endsWith('.mp3'), isTrue);
    });

    test('an empty or symbol-only name still produces a usable file', () {
      expect(
        ringtoneDisplayName(trackName: '', startMs: 0, endMs: 27000),
        'soulfulbhakti-ringtone-track-0.00-0.27.mp3',
      );
      expect(
        ringtoneDisplayName(trackName: '!!!', startMs: 0, endMs: 27000),
        'soulfulbhakti-ringtone-track-0.00-0.27.mp3',
      );
    });

    test('a very long title is capped', () {
      final name = ringtoneDisplayName(
        trackName: 'a' * 200,
        startMs: 0,
        endMs: 27000,
      );
      final slug = name
          .replaceFirst('soulfulbhakti-ringtone-', '')
          .replaceFirst('-0.00-0.27.mp3', '');
      expect(slug.length, lessThanOrEqualTo(60));
    });

    test('the two times are never confusable', () {
      // Seconds are always two digits, so 0.05 cannot read as 0.5.
      expect(ringtoneDisplayName(trackName: 't', startMs: 5000, endMs: 27000),
          contains('-0.05-0.27.mp3'));
      expect(ringtoneDisplayName(trackName: 't', startMs: 0, endMs: 30000),
          contains('-0.00-0.30.mp3'));
    });

    test('an inverted window does not produce a backwards name', () {
      expect(ringtoneDisplayName(trackName: 't', startMs: 60000, endMs: 30000),
          contains('-1.00-1.00.mp3'));
    });
  });

  group('the wiring', () {
    test('Dart sends it and Kotlin uses it', () {
      final service =
          File('lib/services/ringtone/ringtone_service.dart').readAsStringSync();
      final bridge = File(
        'android/app/src/main/kotlin/com/sangeet/app/RingtoneBridge.kt',
      ).readAsStringSync();

      expect(service.contains("'displayName': ringtoneDisplayName("), isTrue);
      expect(service.contains('trackName: trackName'), isTrue);
      expect(bridge.contains('call.argument<String>("displayName")'), isTrue);
      expect(bridge.contains('safeDisplayName'), isTrue);
      // The old timestamp name survives ONLY as the fallback.
      expect(bridge.contains('?: "soulfulbhakti-custom-ringtone-'), isTrue);
    });

    test('the sheet passes the playing track name', () {
      final options =
          File('lib/modules/player/ringtone_options.dart').readAsStringSync();
      expect(options.contains("trackName: track?.name ?? ''"), isTrue);
      expect(options.contains('trackName: trackName'), isTrue);
    });
  });
}
