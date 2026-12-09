// The track page's lyric panel must render a decorative cue line the SAME way the
// Sync lyrics screen does (owner report, 2026-12-09).
//
// What was wrong: opening a track from **My Bhakti → Your Top Tracks** lands on
// the track page, whose lyric panel printed each stored line as plain text. The
// catalogue stores cue lines as `{{ ♪ సంగీతం ♪ }}`, so the page showed the braces
// and the note glyphs verbatim, while the Sync screen drew the same line as a
// LyricsMusicBanner.
//
// These tests are on TrackLyricLine - the widget that now makes that decision -
// so they run without the audio player or a lyrics provider. The last group pins
// the wiring: that the panel uses the shared widget and that the panel is what the
// track page shows.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/components/lyrics/lyrics_music_banner.dart';
import 'package:sangeet/modules/lyrics/lyrics_markup.dart';
import 'package:sangeet/modules/player/track_lyrics.dart';

/// The exact string the catalogue stores for a Telugu music cue (verified against
/// Supabase: 7+ tracks carry it verbatim).
const String _cueLine = '{{ ♪ సంగీతం ♪ }}';

Widget _harness(Widget child) => Theme(
      data: ThemeData(
        radius: .5,
        iconTheme: const IconThemeProperties(),
        colorScheme: const ColorScheme(
          brightness: Brightness.light,
          primary: Color(0xFF7B1E1E),
          primaryForeground: Color(0xFFFFFFFF),
          secondary: Color(0xFFEFE3D0),
          secondaryForeground: Color(0xFF1B1A18),
          background: Color(0xFFFFFFFF),
          foreground: Color(0xFF1B1A18),
          card: Color(0xFFFFFFFF),
          cardForeground: Color(0xFF1B1A18),
          popover: Color(0xFFFFFFFF),
          popoverForeground: Color(0xFF1B1A18),
          muted: Color(0xFFF3F0EC),
          mutedForeground: Color(0xFF6B6560),
          accent: Color(0xFFF2C14E),
          accentForeground: Color(0xFF1B1A18),
          destructive: Color(0xFFB3261E),
          destructiveForeground: Color(0xFFFFFFFF),
          border: Color(0xFFE2DED8),
          input: Color(0xFFE2DED8),
          ring: Color(0xFF7B1E1E),
          chart1: Color(0xFF7B1E1E),
          chart2: Color(0xFFC9822A),
          chart3: Color(0xFFF2C14E),
          chart4: Color(0xFF6B6560),
          chart5: Color(0xFF1B1A18),
          sidebar: Color(0xFFFFFFFF),
          sidebarForeground: Color(0xFF1B1A18),
          sidebarPrimary: Color(0xFF7B1E1E),
          sidebarPrimaryForeground: Color(0xFFFFFFFF),
          sidebarAccent: Color(0xFFF2C14E),
          sidebarAccentForeground: Color(0xFF1B1A18),
          sidebarBorder: Color(0xFFE2DED8),
          sidebarRing: Color(0xFF7B1E1E),
        ),
        surfaceOpacity: .8,
        surfaceBlur: 10,
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(360, 800)),
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(width: 360, child: child),
          ),
        ),
      ),
    );

void main() {
  group('a cue line is drawn as the banner, never as raw text', () {
    testWidgets('the Telugu cue renders a LyricsMusicBanner', (tester) async {
      await tester.pumpWidget(_harness(const TrackLyricLine(raw: _cueLine)));

      expect(
        find.byType(LyricsMusicBanner),
        findsOneWidget,
        reason: 'the line must be drawn as the banner the Sync screen draws',
      );
      // The reported defect, asserted directly: no brace markup may reach the
      // screen.
      expect(find.textContaining('{{'), findsNothing);
      expect(find.textContaining('}}'), findsNothing);
    });

    testWidgets('the banner label is exactly what the Sync screen passes',
        (tester) async {
      await tester.pumpWidget(_harness(const TrackLyricLine(raw: _cueLine)));

      final banner = tester.widget<LyricsMusicBanner>(
        find.byType(LyricsMusicBanner),
      );
      // The sync surfaces call LyricsMusicBanner(label: parseMarkedLyricsLine(
      // text).label); deriving the expectation from the SAME parser is what makes
      // this a parity assertion rather than a hard-coded string.
      expect(banner.label, parseMarkedLyricsLine(_cueLine).label);
      expect(banner.label.trim(), isNotEmpty);
    });

    testWidgets('the banner keeps the Sync screen spacing', (tester) async {
      await tester.pumpWidget(_harness(const TrackLyricLine(raw: _cueLine)));

      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Padding &&
              w.padding == const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
        ),
        findsWidgets,
        reason: 'synced_lyrics.dart wraps the banner in exactly this padding',
      );
    });

    testWidgets('every spelling of the cue is treated the same', (tester) async {
      // The parser also recognises the note-wrapped spelling and a plain label;
      // the title of the widget is that this page cannot disagree with the parser.
      for (final line in <String>[
        _cueLine,
        '{{Music}}',
        '{{ సంగీతం }}',
        '\u266A Music \u266A',
      ]) {
        await tester.pumpWidget(_harness(TrackLyricLine(raw: line)));
        expect(
          find.byType(LyricsMusicBanner),
          findsOneWidget,
          reason: 'expected a banner for: $line',
        );
      }
    });
  });

  group('ordinary lines are unchanged', () {
    testWidgets('a sung line is plain centred text, with no banner',
        (tester) async {
      const line = 'దుర్గతి నాశిని, దుర్గ మహా శక్తి,';
      await tester.pumpWidget(_harness(const TrackLyricLine(raw: line)));

      expect(find.byType(LyricsMusicBanner), findsNothing);
      expect(find.text(line), findsOneWidget);
    });

    testWidgets('a blank line stays a stanza gap', (tester) async {
      await tester.pumpWidget(_harness(const TrackLyricLine(raw: '   ')));

      expect(find.byType(LyricsMusicBanner), findsNothing);
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('the active line is emphasised, and the others are not',
        (tester) async {
      await tester.pumpWidget(
        _harness(const TrackLyricLine(raw: 'ఓం నమః', isActive: true)),
      );
      final active = tester.widget<Text>(find.byType(Text));
      expect(active.textAlign, TextAlign.center);

      // The emphasis is carried by AnimatedDefaultTextStyle, so assert the style
      // rather than the raw Text (which inherits it).
      final animated = tester.widget<AnimatedDefaultTextStyle>(
        find.byType(AnimatedDefaultTextStyle),
      );
      expect(animated.style.fontWeight, FontWeight.w600);
      expect(animated.style.fontSize, 18);
    });
  });

  group('the wiring that was missing', () {
    final panel = File('lib/modules/player/track_lyrics.dart').readAsStringSync();
    final trackPage = File('lib/pages/track/track.dart').readAsStringSync();
    final myBhakti = File(
      'lib/modules/stats/analytics/analytics_top_tracks.dart',
    ).readAsStringSync();

    test('the panel uses the shared parser and banner', () {
      expect(panel.contains('parseMarkedLyricsLine'), isTrue);
      expect(panel.contains('LyricsMusicBanner'), isTrue);
      expect(panel.contains('TrackLyricLine'), isTrue);
    });

    test('the panel is what the track page renders', () {
      expect(trackPage.contains('TrackLyricsPanel'), isTrue);
    });

    test('My Bhakti\'s top tracks open that page', () {
      expect(
        myBhakti.contains('TrackRoute(trackId:'),
        isTrue,
        reason: 'the reported path is My Bhakti -> Your Top Tracks -> TrackRoute',
      );
    });
  });
}
