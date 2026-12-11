// "Set as Wallpaper" on the cover, and the ringtone label (owner, 2026-12-11).
//
//  1. The wallpaper action moved from the player's secondary glyph row ONTO the cover,
//     as a full-width band across its bottom edge, matching the owner's reference.
//     It must render nothing for a track with no wallpapers - a band that opens an
//     empty sheet is a dead control.
//  2. The ringtone action's label reads "Set as Ringtone", not "Add Ringtone".
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final player = File('lib/modules/player/player.dart').readAsStringSync();
  final actions = File('lib/modules/player/player_actions.dart').readAsStringSync();
  final wallpaper =
      File('lib/modules/player/wallpaper_action_button.dart').readAsStringSync();
  final ringtone =
      File('lib/modules/player/ringtone_action_button.dart').readAsStringSync();

  group('the wallpaper action lives on the cover', () {
    test('the cover renders the bar at its bottom edge', () {
      expect(player.contains('PlayerWallpaperBar'), isTrue);
      // Bottom-aligned so it sits ON the artwork, and inside the ClipRRect so it
      // inherits the cover's rounded corners.
      final barIndex = player.indexOf('PlayerWallpaperBar');
      final region = player.substring(
        (barIndex - 700).clamp(0, barIndex),
        barIndex,
      );
      expect(region.contains('bottom: 0'), isTrue);
    });

    test('the bar is a full-width band with the exact reference wording', () {
      expect(wallpaper.contains("'Set as Wallpaper'"), isTrue);
      expect(wallpaper.contains('width: double.infinity'), isTrue);
      // A solid scrim, because it sits on a photograph: the same 0.62 floor the
      // My Bhakti header uses to keep white text above 4.5:1.
      expect(wallpaper.contains('alpha: 0.62'), isTrue);
    });

    test('it still opens the existing wallpaper sheet rather than a new flow', () {
      expect(wallpaper.contains('showTrackWallpaperSheet'), isTrue);
    });

    test('it renders nothing when the track has no wallpapers', () {
      // Both the bar and the old button must bail out before drawing anything.
      final bails = RegExp(r'wallpapers == null \|\| wallpapers\.isEmpty')
          .allMatches(wallpaper)
          .length;
      expect(bails, greaterThanOrEqualTo(2),
          reason: 'bar and button must both hide when the list is empty');
    });

    test('there is only ONE control for it in the player', () {
      // The old glyph in the action row is gone; two controls for one action on one
      // screen is exactly the duplication this change removes.
      expect(actions.contains('WallpaperActionButton()'), isFalse);
    });
  });

  // Owner instruction, 2026-12-11: the label is the single word "Ringtone"
  // (it read "Set as Ringtone", and "Add Ringtone" before that).
  group('the ringtone action is labelled "Ringtone"', () {
    test('the visible label is the short one', () {
      expect(ringtone.contains("Text('Ringtone')"), isTrue);
      expect(ringtone.contains("Text('Set as Ringtone')"), isFalse);
      expect(ringtone.contains("Text('Add Ringtone')"), isFalse);
    });

    test('the label still fits on one line', () {
      // The one-word label is short, but the FittedBox stays so the row keeps its
      // height whatever wording it carries later.
      final labelIndex = ringtone.indexOf("Text('Ringtone')");
      final region = ringtone.substring(
        (labelIndex - 700).clamp(0, labelIndex),
        labelIndex,
      );
      expect(region.contains('FittedBox'), isTrue);
    });
  });
}
