// Two owner reports of 2026-12-11, pinned by measurement rather than by eye.
//
//  1. THE SPLASH RING crossed the logo. Measured: `assets/branding/app-icon.png`
//     drawn at 120dp has opaque pixels up to 71dp from its centre, and the old arc's
//     centre line sat at 68dp with a 3dp stroke (outer edge 69.5dp) - so it really
//     did cross the mark. The ring must now clear the artwork with a visible gap and
//     still stay inside the ambient glow.
//
//  2. OFFLINE DOWNLOADS must play while signed out. The Downloads screen used to run
//     the network-dependent sign-in gate before playing a file that was already on
//     the device, so an offline listener got a spinner that never resolved.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/modules/splash/splash_screen.dart';

void main() {
  group('the splash ring wraps the logo without crossing it', () {
    test('the ring is a circle around the mark, not through it', () {
      // The ring's INNER edge is the closest it ever comes to the artwork.
      expect(
        SplashScreen.ringInnerRadius,
        greaterThan(SplashScreen.logoOpaqueRadius),
        reason: 'the ring crosses the logo, which is the owner report',
      );
    });

    test('there is a visible gap, not a hairline', () {
      final gap = SplashScreen.ringInnerRadius - SplashScreen.logoOpaqueRadius;
      expect(
        gap,
        greaterThanOrEqualTo(4.0),
        reason: 'a 1-2dp gap still reads as touching at 120dp',
      );
    });

    test('it grew, rather than shrinking the logo', () {
      // The old geometry: 172 box, 18 inset, 3 stroke -> inner edge at 66.5dp.
      const oldInnerEdge = (172 - 2 * 18) / 2 - 3 / 2;
      expect(
        SplashScreen.ringInnerRadius,
        greaterThan(oldInnerEdge),
        reason: 'the owner asked for a BIGGER radius',
      );
    });

    test('it stays inside the ambient glow behind it', () {
      final outerEdge = SplashScreen.ringRadius + SplashScreen.ringStrokeWidth / 2;
      expect(outerEdge, lessThan(80.0), reason: 'the 160dp glow is the limit');
    });

    test('the constants are wired into the widget', () {
      final source = File(
        'lib/modules/splash/splash_screen.dart',
      ).readAsStringSync();
      expect(source.contains('SplashScreen.spinnerBoxSize'), isTrue);
      expect(source.contains('EdgeInsets.all(SplashScreen.ringInset)'), isTrue);
      expect(source.contains('strokeWidth: SplashScreen.ringStrokeWidth'), isTrue);
    });
  });

  group('offline downloads play without an account', () {
    final downloads = File('lib/pages/downloads/downloads_page.dart')
        .readAsStringSync();
    final gate = File(
      'lib/modules/monetization/premium_access.dart',
    ).readAsStringSync();

    test('the Downloads screen no longer runs the sign-in gate', () {
      // The gate waits on Clerk and then opens a sign-in sheet; offline neither can
      // complete, which is the spinner that span forever.
      // The COMMENT above the play path names the old call, so assert on the call\n      // form rather than on the bare identifier.\n      expect(\n        downloads.contains('if (!await PremiumAccess.requireSignInToPlay'),\n        isFalse,\n      );
    });

    test('a local track bypasses the gate wherever it is played', () {
      expect(gate.contains('SangeetLocalTrackObject'), isTrue);
      // The bypass must run BEFORE the sign-in check in gateTrackPlay.
      final bypass = gate.indexOf('track is SangeetLocalTrackObject');
      final signIn = gate.indexOf('if (!await requireSignInToPlay(context, ref))',
          bypass);
      expect(bypass, greaterThan(0));
      expect(signIn, greaterThan(bypass),
          reason: 'the local-track bypass must come first');
    });
  });
}
