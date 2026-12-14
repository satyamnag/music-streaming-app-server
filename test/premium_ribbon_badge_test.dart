// The ribbon badge must be portrait, and must be visible to EVERY non-subscriber -
// including signed-out users (owner instruction, 2026-12-12).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/components/premium/paid_crown_badge.dart';

void main() {
  final badge = File('lib/components/premium/paid_crown_badge.dart').readAsStringSync();
  final access = File('lib/modules/monetization/premium_access.dart').readAsStringSync();

  test('the badge renders the supplied ribbon', () {
    expect(badge.contains("assets/images/premium_ribbon.png"), isTrue);
    expect(badge.contains('premium_badge.png'), isFalse, reason: 'rosette is superseded');
    expect(File('assets/images/premium_ribbon.png').existsSync(), isTrue);
  });

  test('the badge box is portrait, so the pennant is not shrunk', () {
    expect(badge.contains('height: size * 1.85'), isTrue);
    expect(badge.contains('liftFraction = 0.05'), isTrue);
  });

  test('a signed-out viewer is NOT premium, so the badge shows for them', () {
    // isPremiumUser requires a signed-in user: signed out => false => isTrackLocked
    // is true for a paid track => the badge renders.
    final at = access.indexOf('static bool isPremiumUser');
    expect(at, greaterThan(0));
    final body = access.substring(at, (at + 220).clamp(at, access.length));
    expect(body.contains('isSignedIn(ref)'), isTrue,
        reason: 'without this, a logged-out user would be treated as premium');
  });

  test('the paid gate itself is unchanged', () {
    expect(access.contains("track.status == 'paid'"), isTrue);
    expect(access.contains('isPaidTrack(track) && !isPremiumUser(ref)'), isTrue);
  });
}
