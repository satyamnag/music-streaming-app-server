// Alignment of the full-screen player's control rows (owner request, 2026-12-09).
//
// Two separate things were reported and both are pinned here:
//
//  1. the action row's icons did not sit under the transport row's icons
//     (download↔shuffle, timer↔previous, heart↔play, add-to-playlist↔next,
//     share↔repeat);
//  2. the third row's Queue glyph was closer to the left edge than the Lyrics
//     glyph was to the right edge.
//
// WHY THESE TESTS LOOK THE WAY THEY DO
// Rendering the real player needs the audio player, the sleep timer and a signed-in
// session, so the geometry is tested where it is decided instead: the shared slot
// widget both icon rows now use, and the mirror-symmetric pattern the third row
// uses. The wiring (that the real player actually asks for those layouts) is pinned
// by the source assertions at the bottom, which is the same technique the catalogue
// guards in this repository use.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/modules/player/player_ui_metrics.dart';

/// A child of a chosen width, so the layout cannot be right "by luck" because
/// every child happened to be the same size.
Widget _sized(double width, String label) => SizedBox(
      width: width,
      height: 30,
      child: Text(label, textAlign: TextAlign.center),
    );

Widget _frame(Widget child, {double width = 720}) => Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: const MediaQueryData(size: Size(720, 1600)),
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: child),
        ),
      ),
    );

void main() {
  group('PlayerSlotRow puts every child centre on the same fractions', () {
    // Deliberately very different widths, like the real rows: a 38 px download
    // control next to ~44 px icon buttons, and a wider primary play button.
    final widths = <double>[38, 44, 64, 44, 30];

    testWidgets('centres are width * (i + 0.5) / count regardless of child size',
        (tester) async {
      await tester.pumpWidget(
        _frame(PlayerSlotRow(
          children: [
            for (var i = 0; i < widths.length; i++) _sized(widths[i], 'c$i'),
          ],
        )),
      );

      for (var i = 0; i < widths.length; i++) {
        final rect = tester.getRect(find.text('c$i'));
        expect(
          rect.center.dx,
          closeTo(720 * (i + 0.5) / widths.length, 0.5),
          reason: 'slot $i must be centred on its own fraction of the width',
        );
      }
    });

    testWidgets(
        'two rows with DIFFERENT child sizes and the same count share centres',
        (tester) async {
      // This is the actual report: the transport row and the action row hold
      // children of different widths, so with spaceEvenly their centres diverged.
      const transportWidths = <double>[44, 44, 64, 44, 44]; // play is wider
      const actionWidths = <double>[38, 44, 44, 44, 44]; // download is narrower

      await tester.pumpWidget(_frame(Column(
        children: [
          PlayerSlotRow(
            children: [
              for (var i = 0; i < transportWidths.length; i++)
                _sized(transportWidths[i], 't$i'),
            ],
          ),
          PlayerSlotRow(
            children: [
              for (var i = 0; i < actionWidths.length; i++)
                _sized(actionWidths[i], 'a$i'),
            ],
          ),
        ],
      )));

      for (var i = 0; i < 5; i++) {
        final transport = tester.getRect(find.text('t$i'));
        final action = tester.getRect(find.text('a$i'));
        expect(
          action.center.dx,
          closeTo(transport.center.dx, 0.01),
          reason: 'action $i must be centred under transport $i',
        );
      }
    });

    testWidgets('a placeholder keeps the grid, so the others do not shift',
        (tester) async {
      // A downloaded/offline track has no like control; its slot is kept empty
      // rather than removed, or every icon after it would move.
      await tester.pumpWidget(_frame(PlayerSlotRow(
        children: [
          _sized(44, 'x0'),
          _sized(44, 'x1'),
          const SizedBox.shrink(),
          _sized(44, 'x3'),
          _sized(44, 'x4'),
        ],
      )));

      expect(
        tester.getRect(find.text('x3')).center.dx,
        closeTo(720 * 3.5 / 5, 0.5),
        reason: 'the slot after the placeholder must stay on its own fraction',
      );
    });
  });

  group('the third row is mirror-symmetric', () {
    // A labelled action, built the way the player builds one: [glyph][label] or
    // [label][glyph], with the button's own horizontal padding around it.
    Widget action({
      required Key glyphKey,
      required String label,
      required bool iconAfterLabel,
    }) {
      final glyph = SizedBox(key: glyphKey, width: 22, height: 22);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!iconAfterLabel) glyph,
            if (!iconAfterLabel) const SizedBox(width: 8),
            Text(label),
            if (iconAfterLabel) const SizedBox(width: 8),
            if (iconAfterLabel) glyph,
          ],
        ),
      );
    }

    Widget thirdRow({required bool mirrored}) {
      return _frame(Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: action(
                glyphKey: const Key('queueGlyph'),
                label: 'Queue',
                iconAfterLabel: false,
              ),
            ),
          ),
          const Expanded(child: Center(child: Text('Add Ringtone'))),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: action(
                glyphKey: const Key('lyricsGlyph'),
                label: 'Lyrics',
                iconAfterLabel: mirrored,
              ),
            ),
          ),
        ],
      ));
    }

    testWidgets('both outer glyphs are equidistant from their own edge',
        (tester) async {
      await tester.pumpWidget(thirdRow(mirrored: true));

      final queue = tester.getRect(find.byKey(const Key('queueGlyph')));
      final lyrics = tester.getRect(find.byKey(const Key('lyricsGlyph')));

      expect(queue.left, closeTo(720 - lyrics.right, 0.01),
          reason: 'the two outer glyphs must be the same distance from the '
              'screen edges');
      expect(queue.left, greaterThan(0),
          reason: 'the glyph must keep the button padding, not touch the edge');
    });

    testWidgets('with both glyphs leading, the two are NOT equidistant',
        (tester) async {
      // The documented reason for mirroring: a leading glyph on the right-hand
      // item is always one label-width away from its edge, so no spacing tweak
      // can equalise the two. If this ever starts passing, the mirror is no
      // longer needed and the comment in player.dart should be revisited.
      await tester.pumpWidget(thirdRow(mirrored: false));

      final queue = tester.getRect(find.byKey(const Key('queueGlyph')));
      final lyrics = tester.getRect(find.byKey(const Key('lyricsGlyph')));

      expect(
        (720 - lyrics.right) - queue.left,
        greaterThan(20),
        reason: 'the leading-glyph layout leaves the right glyph far from its '
            'edge, which is the reported asymmetry',
      );
    });
  });

  group('the real player asks for those layouts', () {
    final source =
        File('lib/modules/player/player.dart').readAsStringSync();

    test('both icon rows opt into the shared five-slot grid', () {
      expect(
        source.contains('PlayerControls(alignSlots: true)'),
        isTrue,
        reason: 'the transport row is the reference the actions align to',
      );
      expect(
        source.contains('alignSlots: true,'),
        isTrue,
        reason: 'the action row must use the same grid',
      );
      expect(
        source.contains('PlayerActions(') && source.contains('showShare: true'),
        isTrue,
      );
    });

    test('the third row mirrors Queue and Lyrics', () {
      expect(
        source.contains('iconAfterLabel: true'),
        isTrue,
        reason: 'Lyrics must carry its glyph on the outside (right)',
      );
      expect(
        RegExp(r'Alignment\.centerLeft').hasMatch(source),
        isTrue,
        reason: 'Queue must be pinned to the left edge of its slot',
      );
      expect(
        RegExp(r'Alignment\.centerRight').hasMatch(source),
        isTrue,
        reason: 'Lyrics must be pinned to the right edge of its slot',
      );
    });

    test('the other players are deliberately left alone', () {
      // The bottom player and the desktop mini-lyrics player keep their previous
      // geometry: alignSlots defaults to false.
      final controls =
          File('lib/modules/player/player_controls.dart').readAsStringSync();
      final actions =
          File('lib/modules/player/player_actions.dart').readAsStringSync();
      expect(controls.contains('this.alignSlots = false'), isTrue);
      expect(actions.contains('this.alignSlots = false'), isTrue);
    });
  });
}
