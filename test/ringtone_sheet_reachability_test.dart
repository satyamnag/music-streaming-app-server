// The ringtone builder must stay reachable on a small screen (device report, 2026-12-12).
//
// Its content was taller than the dialog box: Flutter painted the overflow, but the hit
// box stopped at the constrained height, so Preview / Cancel / Set as ringtone were
// visible and unclickable on a 720x1600 device - only the chips and steppers above them
// responded. Proven on the device: those three ignored taps while a tap on the barrier
// dismissed the sheet normally.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source =
      File('lib/modules/player/ringtone_options.dart').readAsStringSync();

  test('the dialog content is scrollable, so its controls stay inside the hit box', () {
    final at = source.indexOf('content: SizedBox(');
    expect(at, greaterThan(0));
    final region = source.substring(at, at + 200);
    expect(region.contains('SingleChildScrollView'), isTrue,
        reason: 'unbounded content pushes the buttons outside the tappable box');
    expect(region.contains('child: body'), isTrue);
  });

  test('the action buttons are still real, enabled buttons', () {
    // The fix is layout only: the handlers must not have been swapped for placeholders.
    expect(source.contains('previewing.value = false;'), isTrue);
    expect(source.contains('setCustomFromStoragePath('), isTrue);
    expect(source.contains("child: Text(context.l10n.cancel)"), isTrue);
  });
}
