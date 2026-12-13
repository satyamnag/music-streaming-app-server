// Three of the owner's 2026-12-12 UI points, each pinned so a later edit cannot silently
// undo them.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final ringtone =
      File('lib/modules/player/ringtone_options.dart').readAsStringSync();
  final wallpaper =
      File('lib/modules/player/wallpaper_action_button.dart').readAsStringSync();
  final carousel =
      File('lib/modules/home/sections/specials_carousel.dart').readAsStringSync();

  group('the ringtone helper line is gone', () {
    test('no "Each tap moves" sentence remains', () {
      expect(ringtone.contains('Each tap moves'), isFalse);
      expect(ringtone.contains('1/100 s'), isFalse);
    });
  });

  group('the wallpaper target buttons cannot be cut off', () {
    test('they live in a Wrap, not in a single actions row', () {
      expect(wallpaper.contains('Wrap('), isTrue);
      expect(wallpaper.contains('WrapAlignment.end'), isTrue);
      expect(wallpaper.contains('runSpacing: 8'), isTrue);
    });

    test('all three choices are still offered, with the same results', () {
      expect(wallpaper.contains("'Home screen'"), isTrue);
      expect(wallpaper.contains("'Lock screen'"), isTrue);
      expect(wallpaper.contains("'Both'"), isTrue);
      expect(wallpaper.contains('WallpaperTarget.home'), isTrue);
      expect(wallpaper.contains('WallpaperTarget.lock'), isTrue);
      expect(wallpaper.contains('WallpaperTarget.both'), isTrue);
    });
  });

  group('the banner title carries a halo', () {
    test('two cream shadows are applied to the title', () {
      expect(carousel.contains('shadows: const ['), isTrue);
      expect(RegExp(r'Shadow\(').allMatches(carousel).length, greaterThanOrEqualTo(2));
      expect(carousel.contains('Color(0xE6F7EEDC)'), isTrue);
      expect(carousel.contains('Color(0xB3F7EEDC)'), isTrue);
    });

    test('the title colour and weight are unchanged by it', () {
      expect(carousel.contains('color: theme.colorScheme.primary,'), isTrue);
      expect(carousel.contains('fontWeight: FontWeight.w700'), isTrue);
    });
  });
}
