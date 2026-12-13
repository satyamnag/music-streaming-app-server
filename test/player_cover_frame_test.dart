// The full player's cover sits in a cream mat (owner reference, 2026-12-12).
//
// The change must be PAINT ONLY: the artwork keeps its 20dp radius and the
// "Set as Wallpaper" band must still be clipped by it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final player = File('lib/modules/player/player.dart').readAsStringSync();

  test('the cover is framed by a cream mat', () {
    expect(player.contains('Color(0xFFFFFDF8)'), isTrue);
    expect(player.contains('padding: const EdgeInsets.all(7)'), isTrue);
    expect(player.contains('BorderRadius.circular(26)'), isTrue);
  });

  test('the artwork keeps its own radius and its wallpaper band', () {
    expect(player.contains('BorderRadius.circular(20)'), isTrue);
    expect(player.contains('PlayerWallpaperBar()'), isTrue);
    expect(player.contains('const Positioned('), isTrue);
  });

  test('the 300dp cap and the shadow are still there', () {
    expect(player.contains('BoxConstraints(maxHeight: 300, maxWidth: 300)'), isTrue);
    expect(player.contains('blurRadius: 18'), isTrue);
  });
}
