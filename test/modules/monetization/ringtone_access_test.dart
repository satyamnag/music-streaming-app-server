import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/modules/monetization/ringtone_access.dart';

void main() {
  group('the ringtone entitlement matrix', () {
    // listener: signedIn x premium; track: free or paid.
    const cases = <String, (bool, bool, bool, bool)>{
      // signedIn, premium, paidTrack -> allowed
      'signed-out, free track': (false, false, false, false),
      'signed-out, paid track': (false, false, true, false),
      'signed-out but premium flag stale': (false, true, false, false),
      'free listener, free track': (true, false, false, true),
      'free listener, paid track': (true, false, true, false),
      'paid listener, free track': (true, true, false, true),
      'paid listener, paid track': (true, true, true, true),
      'paid listener, paid track with stale sign-in': (false, true, true, false),
    };

    cases.forEach((name, expected) {
      test(name, () {
        final (signedIn, premium, paidTrack, allowed) = expected;
        expect(
          canUseTrackForRingtone(
            signedIn: signedIn,
            premium: premium,
            paidTrack: paidTrack,
          ),
          allowed,
        );
      });
    });
  });

  group('unlimited use is a property of the rule itself', () {
    test('the answer never depends on how often it is asked', () {
      for (var attempt = 0; attempt < 100; attempt++) {
        expect(
          canUseTrackForRingtone(
            signedIn: true,
            premium: false,
            paidTrack: false,
          ),
          isTrue,
          reason: 'a free listener may set a free track\'s ringtone again and '
              'again; attempt $attempt must not start failing',
        );
        expect(
          canUseTrackForRingtone(
            signedIn: true,
            premium: true,
            paidTrack: true,
          ),
          isTrue,
          reason: 'a paid listener may set a paid track\'s ringtone again and '
              'again; attempt $attempt must not start failing',
        );
      }
    });
  });
}
