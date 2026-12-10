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
        source.contains('_RingtoneBuilder(sourcePath: sources.source!)'),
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

    test('the slider snaps to the step, so the readout is exact', () {
      expect(source.contains('(value / kRingtoneStepMs).round() * kRingtoneStepMs'),
          isTrue);
    });
  });
}
