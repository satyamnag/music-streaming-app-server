// The My Bhakti header's readability (owner report, 2026-12-09).
//
// The report was "white text overlapping the temple, hard to read". The real cause
// measured off the screenshot was worse than low contrast over artwork: the band's
// fade-to-page-colour started at 72% of the height while the wording sits at ~55-89%,
// so the title and subtitle were WHITE TEXT OVER THE NEAR-CREAM PAGE COLOUR, against
// which no shadow can help.
//
// The fix adds a dark scrim behind the wording and delays the page fade. This test
// proves the guarantee numerically instead of trusting the eye: whatever photograph
// the admin uploads, the scrim keeps white text at WCAG AA.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/modules/stats/analytics/analytics_header.dart';

/// sRGB -> linear, per WCAG 2.x relative luminance.
double _linear(double c) =>
    c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color c) =>
    0.2126 * _linear(c.r) + 0.7152 * _linear(c.g) + 0.0722 * _linear(c.b);

/// WCAG contrast ratio, always >= 1.
double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  /// The fractions of the band's height that the title and subtitle occupy.
  ///
  /// The band is 148dp; the text block is a 27sp title (1.12 line height) + 6dp +
  /// the small subtitle, ending 20dp above the band's bottom - roughly 0.55..0.89.
  /// A generous superset is used so the test does not break on a small type tweak.
  const textBand = [0.55, 0.60, 0.65, 0.70, 0.75, 0.80, 0.88];

  group('the scrim makes the wording readable over ANY photograph', () {
    test('it is fully dark across the whole text band', () {
      for (final f in textBand) {
        expect(
          AnalyticsHeader.scrimOpacityAt(f),
          greaterThanOrEqualTo(0.55),
          reason: 'scrim is too light at ${(f * 100).round()}% of the band',
        );
      }
    });

    test('white text keeps >= 4.5:1 even over a pure WHITE photograph', () {
      // Worst case an admin can upload: a blown-out sky. Everything else is darker,
      // so this is the strongest possible test.
      for (final f in textBand) {
        final scrim = Colors.black.withValues(
          alpha: AnalyticsHeader.scrimOpacityAt(f),
        );
        final backdrop = Color.alphaBlend(scrim, const Color(0xFFFFFFFF));
        final ratio = _contrast(const Color(0xFFFFFFFF), backdrop);
        expect(
          ratio,
          greaterThanOrEqualTo(4.5),
          reason:
              'WCAG AA needs 4.5:1 at ${(f * 100).round()}%; got ${ratio.toStringAsFixed(2)}',
        );
      }
    });

    test('the scrim is ONE FLAT TONE over the artwork, not a ramp', () {
      // Owner, 2026-12-11 (second report): "still it is showing two types of
      // gradients ... there should be only one type of gradient i.e. dark". Every
      // version that varied the strength down the band was read as two washes - a
      // transparent top, then a 38% top. The tone is now identical from the very top
      // to where it turns into the page colour.
      final tone = AnalyticsHeader.scrimAlpha;
      for (final f in [0.0, 0.05, 0.10, 0.20, 0.30, 0.40, 0.50, 0.60, 0.70, 0.80, 0.90]) {
        expect(
          AnalyticsHeader.scrimOpacityAt(f),
          tone,
          reason: 'the scrim changed strength at % of the band',
        );
      }
    });    test('it dissolves again at the bottom edge', () {
      // The band still has to blend into the page, not end in a black bar.
      expect(AnalyticsHeader.scrimOpacityAt(0.99), lessThan(0.1));
      expect(AnalyticsHeader.scrimOpacityAt(1.0), 0);
    });

    test('the tone never dips, and only falls at the page blend', () {
      var previous = AnalyticsHeader.scrimOpacityAt(0.0);
      for (var f = 0.0; f <= 0.90; f += 0.05) {
        final value = AnalyticsHeader.scrimOpacityAt(f);
        expect(value, greaterThanOrEqualTo(previous - 1e-9));
        previous = value;
      }
    });
  });

  group('the wiring', () {
    final source =
        File('lib/modules/stats/analytics/analytics_header.dart').readAsStringSync();

    test('there is ONE gradient, not two stacked ones', () {
      // Owner, 2026-12-11: "a split-tone / two-tone overlay is showing - just show
      // the dark gradient only as one single gradient". The page fade and the scrim
      // are merged, so exactly one DecoratedBox paints the band.
      final painted = 'DecoratedBox('.allMatches(source).length;
      expect(painted, 1, reason: 'a second gradient is the two-tone seam');
      expect(source.contains('stops: const [0.78, 0.93, 1]'), isFalse);
      // The flat tone is what stops it reading as two washes; the ramp constants are
      // gone on purpose, so assert they are NOT back.
      expect(source.contains('scrimInStart'), isFalse);
      expect(source.contains('scrimTopAlpha'), isFalse);
    });
    test('the scrim only exists when there is artwork', () {
      // With no wallpaper the title sits on the page surface and needs no scrim;
      // the plain header must stay pixel-identical.
      final scrimIndex = source.indexOf('AnalyticsHeader.scrimAlpha');
      expect(scrimIndex, greaterThan(0));
      final regionBefore = source.substring(
        math.max(0, scrimIndex - 2000),
        scrimIndex,
      );
      expect(
        regionBefore.contains('if (hasWallpaper)'),
        isTrue,
        reason: 'the scrim must be guarded by hasWallpaper',
      );
    });

    test('the text carries a two-layer shadow as well', () {
      expect(source.contains('blurRadius: 10'), isTrue);
      expect(source.contains('blurRadius: 3'), isTrue);
    });
  });
}
