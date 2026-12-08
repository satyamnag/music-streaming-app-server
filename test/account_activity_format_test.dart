// The prose duration used by the "Your account activity" card (item 20).
//
// It is deliberately different from the app's clock-style player duration: the card
// reads as a sentence ("120 plays · 1h 12m · 7 active days"), so a "1:12:00" there
// would read like a playback position rather than a total.
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/modules/stats/analytics/analytics_account_activity.dart';

void main() {
  test('hours and minutes', () {
    expect(durationFromSeconds(4320), '1h 12m');
    expect(durationFromSeconds(3600), '1h 0m');
  });

  test('minutes only', () {
    expect(durationFromSeconds(720), '12m');
    expect(durationFromSeconds(59), '59s');
  });

  test('zero and negative are "0m", never a negative or blank value', () {
    expect(durationFromSeconds(0), '0m');
    expect(durationFromSeconds(-30), '0m');
  });

  test('sub-minute totals stay in seconds', () {
    expect(durationFromSeconds(1), '1s');
  });
}
