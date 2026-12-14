// The full player's top controls must clear the STATUS BAR (owner report, 2026-12-12):
// the collapse arrow and the (i) button were drawn level with the battery icon.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/modules/player/player.dart';

MediaQueryData _mq({double top = 0, double left = 0, double right = 0}) =>
    MediaQueryData(
      size: const Size(360, 800),
      viewPadding: EdgeInsets.only(top: top, left: left, right: right),
    );

void main() {
  group('the header clears the status bar', () {
    test('a device WITH a status bar inset gets inset + gap', () {
      expect(playerHeaderTopInset(_mq(top: 24), 1), 30);
    });

    test('scaling grows the gap but never the system inset', () {
      expect(playerHeaderTopInset(_mq(top: 24), 2), 36);
    });

    test('a device that reports NO inset still clears the status bar', () {
      // Edge-to-edge Samsung layouts report viewPadding 0 (owner report, 2026-12-13).
      // The floor means the controls can never land on the time or the battery.
      expect(playerHeaderTopInset(_mq(top: 0), 1), 30);
    });

    test('a nonsense scale cannot produce a nonsense inset', () {
      expect(playerHeaderTopInset(_mq(top: 24), 0), 30);
      expect(playerHeaderTopInset(_mq(top: 24), -1), 30);
    });

    test('the inset only ever moves the controls DOWN', () {
      // Every case must be at least the gap, so the controls can never be flush with
      // the status bar again.
      for (final top in [0.0, 8.0, 24.0, 48.0]) {
        expect(playerHeaderTopInset(_mq(top: top), 1),
            greaterThanOrEqualTo(kPlayerHeaderGap));
      }
    });
  });

  group('the wiring', () {
    final source = File('lib/modules/player/player.dart').readAsStringSync();

    test('the header is positioned from the VIEW padding', () {
      expect(source.contains('playerHeaderTopInset('), isTrue);
      expect(source.contains('viewPadding'), isTrue);
      // The old wrapper applied nothing here, which is the defect.
      expect(source.contains('SafeArea(\n              bottom: false,'), isFalse);
    });

    test('horizontal insets are still respected', () {
      expect(source.contains('left: MediaQuery.of(context).viewPadding.left'), isTrue);
      expect(source.contains('right: MediaQuery.of(context).viewPadding.right'), isTrue);
    });
  });
}