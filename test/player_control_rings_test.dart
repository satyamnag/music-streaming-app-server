// The owner's reference of 2026-12-12: a thin ring around every secondary player
// control, and a thin pill around the three bottom actions.
//
// The rings must all be the SAME size. The previous filled discs were sized by their
// child, so the like control's circle was larger than the download and timer circles -
// that inconsistency is what this test exists to prevent from coming back.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/modules/player/player_circle_shell.dart';

void main() {
  group('the ring', () {
    testWidgets('is absent unless asked for', (tester) async {
      await tester.pumpWidget(
        ShadcnApp(
          home: Center(
            child: PlayerCircleShell(child: Icon(SangeetIcons.play)),
          ),
        ),
      );
      await tester.pump();
      // The bare child only: the top bar relies on this.
      expect(find.byType(DecoratedBox), findsNothing);
    });

    testWidgets('is drawn at a fixed size when requested', (tester) async {
      await tester.pumpWidget(
        ShadcnApp(
          home: Center(
            child: PlayerCircleShell(
              ring: true,
              child: Icon(SangeetIcons.play),
            ),
          ),
        ),
      );
      await tester.pump();

      final size = tester.getSize(find.byType(PlayerCircleShell));
      expect(size.width, kPlayerRingSize);
      expect(size.height, kPlayerRingSize);
      expect(find.byType(DecoratedBox), findsWidgets);
    });

    test('the size is fixed, so every ring on the screen matches', () {
      // 44 is well under the smallest slot the player uses (72dp on a 360dp phone).
      expect(kPlayerRingSize, 44);
      expect(kPlayerRingStroke, 1);
    });
  });

  group('the wiring', () {
    final controls =
        File('lib/modules/player/player_controls.dart').readAsStringSync();
    final actions =
        File('lib/modules/player/player_actions.dart').readAsStringSync();
    final player = File('lib/modules/player/player.dart').readAsStringSync();

    test('every transport control is ringed', () {
      final shells = RegExp(r'PlayerCircleShell\(ring: true,').allMatches(controls).length;
      expect(shells, greaterThanOrEqualTo(4),
          reason: 'shuffle, previous, next, repeat');
    });

    test('every secondary action is ringed', () {
      final shells = RegExp(r'PlayerCircleShell\(ring: true,').allMatches(actions).length;
      expect(shells, greaterThanOrEqualTo(5),
          reason: 'download, timer, like, add-to-playlist, share');
    });

    test('the top-bar controls are NOT ringed', () {
      // The reference does not show rings there, and its two buttons must keep the
      // plain look the status-bar fix verified.
      expect(player.contains('PlayerCircleShell(ring: true,'), isFalse);
      expect(RegExp(r'PlayerCircleShell\(').allMatches(player).length,
          greaterThanOrEqualTo(2));
    });

    test('the three bottom actions sit in pills', () {
      final pills = RegExp(r'_PlayerPill\(').allMatches(player).length;
      // 3 uses + the class declaration and its constructor.
      expect(pills, greaterThanOrEqualTo(3));
      expect(player.contains('class _PlayerPill'), isTrue);
    });
  });
}
