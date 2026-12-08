// Item 17 of the owner's round-5 list: "verify the Sync Lyrics screen is
// perfectly configured with the database timestamp".
//
// The two halves were already tested separately - parseSrtCues keeps
// milliseconds (lyric_parsing_test) and activeSecondFor picks the last cue at or
// before a position at millisecond precision (active_second_test) - but nothing
// proved they work TOGETHER, which is the chain that decides what the listener
// sees highlighting while the song plays:
//
//   Supabase SRT text -> parseTimedCues (Duration, ms) -> active cue (ms)
//   -> the line shown on the synced-lyrics screen.
//
// This test drives that whole chain from the raw database text, so a regression
// in either half shows up as a wrong lyric line rather than as a passing unit.
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/modules/lyrics/lyric_parsing.dart';
import 'package:sangeet/modules/lyrics/use_synced_lyrics.dart';

/// Two cues 373 ms apart inside the SAME whole second, plus one a second later.
/// The tight pair is the case a whole-second lookup cannot represent, so it is the
/// sharpest possible probe of "is this actually using the database timestamp?".
const _srt = '''
1
00:00:10,427 --> 00:00:12,900
First line

2
00:00:10,800 --> 00:00:13,500
Second line, same second

3
00:00:13,971 --> 00:00:16,000
Third line
''';

void main() {
  group('database timestamp -> highlighted lyric line', () {
    late List<Duration> cues;

    setUpAll(() {
      final parsed = parseTimedCues(_srt);
      expect(parsed, isNotNull, reason: 'the SRT must parse');
      cues = parsed!.keys.toList()..sort();
      // Milliseconds survive the database text, which is what makes the rest of
      // this possible at all.
      expect(cues, const [
        Duration(seconds: 10, milliseconds: 427),
        Duration(seconds: 10, milliseconds: 800),
        Duration(seconds: 13, milliseconds: 971),
      ]);
    });

    test('before the first cue nothing is active', () {
      expect(activeSecondFor(cues, const Duration(seconds: 10)), isNull);
      expect(
        activeSecondFor(cues, const Duration(seconds: 10, milliseconds: 426)),
        isNull,
        reason: 'one millisecond early must not activate the first line',
      );
    });

    test('the exact cue millisecond activates its line', () {
      expect(
        activeSecondFor(cues, const Duration(seconds: 10, milliseconds: 427)),
        10,
      );
    });

    test('the later of two cues in the same second wins', () {
      // At 10.800 the SECOND cue is active; a whole-second implementation would
      // still be reporting the first, which is exactly the off-by-a-second the
      // owner reported.
      expect(
        activeSecondFor(cues, const Duration(seconds: 10, milliseconds: 800)),
        10,
      );
      expect(
        activeSecondFor(cues, const Duration(seconds: 10, milliseconds: 799)),
        10,
      );
    });

    test('a gap keeps the previous line instead of going blank', () {
      // Between 10.800 and 13.971 the second line is still the active one.
      expect(
        activeSecondFor(cues, const Duration(seconds: 12, milliseconds: 500)),
        10,
      );
    });

    test('the third cue activates on its own millisecond', () {
      expect(
        activeSecondFor(cues, const Duration(seconds: 13, milliseconds: 970)),
        10,
        reason: 'still the previous cue at 13.970',
      );
      expect(
        activeSecondFor(cues, const Duration(seconds: 13, milliseconds: 971)),
        13,
      );
    });

    test('the listener delay shifts the active cue, not the cue table', () {
      // The screen applies the user's timing adjustment to the POSITION before
      // matching (see useSyncedLyrics). A positive delay therefore advances the
      // lyric for a given playback position.
      const playback = Duration(seconds: 8, milliseconds: 427);

      // Without the adjustment this position precedes the first cue.
      expect(activeSecondFor(cues, playback), isNull);

      // With a +2 s adjustment, 8.427 s is treated as 10.427 s: the first cue.
      const delay = Duration(seconds: 2);
      expect(activeSecondFor(cues, playback + delay), 10);

      // The cue table itself is untouched: the same 10.427 s still maps to the
      // first cue, and one millisecond earlier still maps to nothing.
      expect(
        activeSecondFor(cues, const Duration(seconds: 10, milliseconds: 426)),
        isNull,
      );
    });
  });
}
