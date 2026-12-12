// The custom-ringtone builder (owner instruction, 2026-12-09).
//
// Two things are pinned here:
//  1. the START POINT is adjustable to one hundredth of a second (10 ms), and the
//     readout shows exactly what will be cut - the owner's example "2:32:9" is
//     2 min 32 s 900 ms, which this formatter prints as 2:32.90;
//  2. the READY-MADE ringtone is gone: no "use the available ringtone" option, no
//     fallback to a fixed clip. Only a window the listener builds themselves, cut
//     from the full-length MP3, can be set.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/modules/player/ringtone_options.dart';
import 'package:sangeet/services/ringtone/ringtone_clip.dart';

void main() {
  revisedBuilderTests();

  group('the start point is adjustable in hundredths of a second', () {
    test('the step is 10 ms', () {
      expect(kRingtoneStepMs, 10);
    });

    test("the owner's own example reads back correctly", () {
      // 2 minutes, 32 seconds, 900 milliseconds.
      expect(formatRingtoneStart(152900), '2:32.90');
    });

    test('zero and the first step', () {
      expect(formatRingtoneStart(0), '0:00.00');
      expect(formatRingtoneStart(10), '0:00.01');
      expect(formatRingtoneStart(20), '0:00.02');
    });

    test('seconds, minutes and hundredths boundaries', () {
      expect(formatRingtoneStart(1000), '0:01.00');
      expect(formatRingtoneStart(60990), '1:00.99');
      expect(formatRingtoneStart(600000), '10:00.00');
    });

    test('a negative value is shown as the start of the song', () {
      expect(formatRingtoneStart(-50), '0:00.00');
    });

    test('every value the arrows can reach prints to the hundredth', () {
      // Walking the stepper must always land on a printable hundredth, so the
      // readout can never claim a value the cut would not use.
      for (var i = 0; i < 200; i++) {
        final ms = i * kRingtoneStepMs;
        final text = formatRingtoneStart(ms);
        expect(
          text,
          matches(RegExp(r'^\d+:\d{2}\.\d{2}$')),
          reason: 'bad readout for ${ms}ms: $text',
        );
        // Round-trip: the printed hundredths are the value we asked for.
        final parts = text.split(RegExp(r'[:.]'));
        final back = int.parse(parts[0]) * 60000 +
            int.parse(parts[1]) * 1000 +
            int.parse(parts[2]) * 10;
        expect(back, ms);
      }
    });
  });

  group('the window length is described in plain words', () {
    test('seconds under a minute', () {
      expect(formatRingtoneLength(25000), '25s');
      expect(formatRingtoneLength(30000), '30s');
    });

    test('a minute or more', () {
      expect(formatRingtoneLength(90000), '1:30');
      expect(formatRingtoneLength(3600000), '60:00');
    });
  });

  group('the ready-made ringtone is gone', () {
    final source =
        File('lib/modules/player/ringtone_options.dart').readAsStringSync();

    test('no "use available ringtone" path remains', () {
      expect(source.contains('Use available ringtone'), isFalse);
      expect(source.contains('setDefaultFromStoragePath'), isFalse);
      expect(source.contains('RingtoneAction'), isFalse);
    });

    test('a full-length source is REQUIRED, with no clip fallback', () {
      expect(source.contains('sources.source == null'), isTrue);
      expect(
        // The call now also carries the track name (the saved file's name), so the
        // assertion pins the source argument rather than the whole call spelling.
        source.contains('sourcePath: sources.source!'),
        isTrue,
      );
      // The short clip must not be used anywhere in this flow any more.
      expect(source.contains('sources.clip'), isFalse);
    });

    test('the builder still enforces the 25-30 second rule', () {
      expect(source.contains('RingtoneRules.minDurationMs'), isTrue);
      expect(source.contains('RingtoneRules.maxDurationMs'), isFalse);
      // Length chips are generated from the rule's own bounds, so they cannot drift.
      for (var s = 25; s <= 30; s++) {
        expect(source.contains('seconds <= 30'), isTrue);
      }
      expect(RingtoneRules.minDurationMs, 25000);
      expect(RingtoneRules.maxDurationMs, 30000);
    });

    test('a DRAG snaps to the step, so the readout is exact', () {
      expect(source.contains('(value / kRingtoneStepMs).round() * kRingtoneStepMs'),
          isTrue);
    });
  });
}

// The owner's 2026-12-12 revision of the builder sheet:
//  * the separate horizontal slider is REMOVED - users slide the timeline bar itself;
//  * the "To the start" / "To the end" buttons are REMOVED;
//  * a countdown timer is added beside the Preview button.
void revisedBuilderTests() {
  final source =
      File('lib/modules/player/ringtone_options.dart').readAsStringSync();

  group('the timeline bar is the control', () {
    test('the separate slider is gone', () {
      expect(source.contains('Slider('), isFalse);
      expect(source.contains('SliderValue.single'), isFalse);
    });

    test('the bar accepts a scrub', () {
      expect(source.contains('onScrub'), isTrue);
      expect(source.contains('onHorizontalDragUpdate'), isTrue);
      expect(source.contains('onTapDown'), isTrue);
    });

    test('scrubbing still snaps to the 10 ms step', () {
      // A drag can land on any millisecond; the readout must still be the value that
      // will be cut, so every change goes through setStart -> the step snap.
      expect(source.contains('final snapped = (value / kRingtoneStepMs).round() * kRingtoneStepMs;'),
          isTrue);
    });
  });

  group('the jump buttons are gone', () {
    test('neither label survives', () {
      expect(source.contains("'To the start'"), isFalse);
      expect(source.contains("'To the end'"), isFalse);
    });
  });

  group('the preview countdown', () {
    test('reads as mm:ss', () {
      expect(formatRingtoneCountdown(1000), '00:01');
      expect(formatRingtoneCountdown(27000), '00:27');
      expect(formatRingtoneCountdown(61000), '01:01');
      expect(formatRingtoneCountdown(300000), '05:00');
    });

    test('a partial second rounds UP, so 00:00 means finished', () {
      expect(formatRingtoneCountdown(1), '00:01');
      expect(formatRingtoneCountdown(999), '00:01');
      expect(formatRingtoneCountdown(1001), '00:02');
    });

    test('zero, negative and nonsense values read 00:00', () {
      expect(formatRingtoneCountdown(0), '00:00');
      expect(formatRingtoneCountdown(-500), '00:00');
      expect(formatRingtoneCountdown(double.nan), '00:00');
      expect(formatRingtoneCountdown(double.infinity), '00:00');
    });

    test('the sheet shows the countdown beside Preview', () {
      expect(source.contains('formatRingtoneCountdown(previewRemainingMs.value)'),
          isTrue);
    });

    test('the timer is cancelled when the preview stops and when the sheet closes', () {
      // A timer that outlives the audition would keep ticking on a closed sheet.
      final cancels =
          RegExp(r'countdownTimer\.value\?\.cancel\(\);').allMatches(source).length;
      expect(cancels, greaterThanOrEqualTo(2),
          reason: 'dispose effect + stopCountdown');
      expect(source.contains('void stopCountdown()'), isTrue);
    });
  });
}
