// Owner batch 2 (2026-12-12): watermark placeholder, no pills on the player's three bottom
// actions, and a higher volume bar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/components/image/universal_image.dart';

void main() {
  final player = File('lib/modules/player/player.dart').readAsStringSync();

  test('the loading placeholder is the composed brand watermark', () {
    expect(kArtworkPlaceholder, 'assets/images/cover_watermark.png');
    expect(File(kArtworkPlaceholder).existsSync(), isTrue);
    // The raw white source must not be used directly: it is white-on-transparent and
    // would be invisible on a light placeholder.
    final raw = File('assets/images/watermark.png');
    expect(raw.existsSync(), isTrue);
  });

  test('the watermark asset is square, so no cover or banner can clip it', () {
    // 1024x1024 with the mark in the central 36%: a 3:1 banner crop keeps 33..67%.
    final bytes = File('assets/images/cover_watermark.png').readAsBytesSync();
    // PNG IHDR: width/height are big-endian ints at offsets 16 and 20.
    int be32(int o) => (bytes[o] << 24) | (bytes[o + 1] << 16) | (bytes[o + 2] << 8) | bytes[o + 3];
    expect(be32(16), be32(20), reason: 'a square canvas is what makes crops safe');
  });

  test('the three bottom actions no longer carry a pill', () {
    // The wrapper is a no-op now; it must return the child and paint nothing.
    final at = player.indexOf('class _PlayerPill');
    expect(at, greaterThan(0));
    final body = player.substring(at, (at + 700).clamp(at, player.length));
    expect(body.contains('Widget build(BuildContext context) => child;'), isTrue);
    expect(body.contains('Border.all'), isFalse);
    expect(body.contains('BorderRadius.circular(999)'), isFalse);
  });

  test('the volume bar sits higher above the bottom edge', () {
    expect(player.contains('const Gap(44)'), isTrue);
    expect(player.contains('const Gap(24)'), isFalse);
  });

  test('the three actions themselves are untouched', () {
    expect(player.contains('SangeetIcons.queue'), isTrue);
    expect(player.contains('RingtoneActionButton(showLabel: true)'), isTrue);
    expect(player.contains('SangeetIcons.music'), isTrue);
  });
}
