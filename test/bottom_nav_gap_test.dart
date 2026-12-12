// The bottom-bar gap (owner request, 2026-12-12).
//
// The four labels sat on the very bottom edge of the screen, with the system gesture
// bar drawn over them. The gap is part of the bar's total height so the mini player,
// which positions itself from that same constant, keeps sitting exactly on top of it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/modules/root/spotube_navigation_bar.dart';

void main() {
  final source = File(
    'lib/modules/root/spotube_navigation_bar.dart',
  ).readAsStringSync();

  test('the bar reserves 12dp under the labels', () {
    expect(kNavigationBarBottomGap, 12);
  });

  test('the gap is INSIDE the shared height, not added on top of it', () {
    // If it were additional, the player's slide maths (which multiplies
    // kNavigationBarHeight) would put the mini player 12dp inside the bar.
    expect(kNavigationBarHeight, 76);
    expect(kNavigationBarContentHeight, 64);
    expect(kNavigationBarHeight, kNavigationBarContentHeight + kNavigationBarBottomGap);
  });

  test('the bar actually draws the gap', () {
    expect(source.contains('SizedBox(height: kNavigationBarBottomGap)'), isTrue);
  });

  test('the four labels are untouched', () {
    // This change is spacing only: no tab added, removed, renamed or reordered.
    expect(source.contains('labelType: NavigationLabelType.all'), isTrue);
    expect(source.contains('labelPosition: NavigationLabelPosition.bottom'), isTrue);
  });
}