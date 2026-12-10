// Reproduces the owner's report (2026-12-09): the track page for "Darshanamu Neeyara"
// showed "Sorry, unable find lyrics for this track", although the catalogue holds a
// 5,220-byte SRT timeline and 1,429 bytes of plain lyrics for that exact track.
//
// The fixtures are the REAL database payload for
// id 72029c9c-9ed0-43c5-a0c0-f0744a98c61d, downloaded with the anon key, so this test
// answers the only question that matters: can the app's own parsers read what the
// catalogue actually stores for that track?
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/modules/lyrics/lyric_parsing.dart';
import 'package:sangeet/modules/player/track_lyrics.dart';

void main() {
  panelStateTests();

  final srt = File('test/fixtures/darsanamu_neeyara_synced.srt').readAsStringSync();
  final plain =
      File('test/fixtures/darsanamu_neeyara_plain.txt').readAsStringSync();

  group('the real payload for Darshanamu Neeyara', () {
    test('is SRT, and the app recognises it as SRT', () {
      expect(srt.contains('-->'), isTrue, reason: 'stored format is SRT');
      expect(looksLikeSrt(srt), isTrue);
    });

    test('parseTimedCues produces cues', () {
      final cues = parseTimedCues(srt);
      expect(cues, isNotNull, reason: 'cue parsing must not give up on this file');
      expect(cues!.isNotEmpty, isTrue);
      expect(cues.length, greaterThan(20), reason: 'the file holds 30+ cues');
      // The first cue is the music banner, timed from 0.
      expect(cues.keys.first, Duration.zero);
    });

    test('parseTimedSlices produces the singing lines', () {
      final slices = parseTimedSlices(srt);
      expect(slices, isNotEmpty);
      expect(slices.length, greaterThan(20));
      expect(
        slices.map((s) => s.text).any((t) => t.contains('దర్శనము నీయర')),
        isTrue,
        reason: 'the first sung line must survive parsing',
      );
      // The banner cue must survive too - it is what the Sync screen draws.
      expect(
        slices.map((s) => s.text).any((t) => t.contains('సంగీతం')),
        isTrue,
      );
    });

    test('the plain lyrics are a usable fallback on their own', () {
      final lines = plain
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      expect(lines.length, greaterThan(20));
      expect(lines.any((l) => l.contains('దర్శనము')), isTrue);
    });
  });
}

// The state rule the panel obeys. This is the actual defect from the report:
// a failed load was printed as "this track has no lyrics".
void panelStateTests() {
  group('the panel never calls a failure "no lyrics"', () {
    test('lines win over everything', () {
      expect(
        lyricsPanelState(hasLines: true, isLoading: true, hasError: true),
        LyricsPanelState.lines,
      );
    });

    test('an in-flight request is loading, not an answer', () {
      expect(
        lyricsPanelState(hasLines: false, isLoading: true, hasError: false),
        LyricsPanelState.loading,
      );
    });

    test('a FAILED request is a failure, and is retryable', () {
      expect(
        lyricsPanelState(hasLines: false, isLoading: false, hasError: true),
        LyricsPanelState.failed,
        reason: 'this is what the owner saw as "unable find lyrics"',
      );
    });

    test('only a successful, genuinely empty result is "no lyrics"', () {
      expect(
        lyricsPanelState(hasLines: false, isLoading: false, hasError: false),
        LyricsPanelState.empty,
      );
    });
  });

  group('the fixes are wired', () {
    final panel =
        File('lib/modules/player/track_lyrics.dart').readAsStringSync();
    final page = File('lib/pages/track/track.dart').readAsStringSync();
    final provider = File('lib/provider/lyrics/synced.dart').readAsStringSync();

    test('the panel decides through the shared rule', () {
      expect(panel.contains('lyricsPanelState('), isTrue);
      expect(panel.contains('LyricsPanelState.failed'), isTrue);
      // The retry must invalidate the provider, or the button does nothing.
      expect(panel.contains('ref.invalidate(syncedLyricsProvider(track))'), isTrue);
    });

    test('the track page no longer asks for lyrics with the placeholder track', () {
      expect(page.contains('trackQuery.asData?.value == null'), isTrue);
      expect(page.contains('ShimmerLyrics()'), isTrue);
      expect(page.contains('_LyricsUnavailable'), isTrue);
    });

    test('the lyrics read retries once before giving up', () {
      expect(provider.contains('for (var attempt = 0; attempt < 2; attempt++)'), isTrue);
      expect(provider.contains('Duration(milliseconds: 350)'), isTrue);
    });
  });
}
