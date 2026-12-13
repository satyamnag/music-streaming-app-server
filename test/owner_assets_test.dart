// Owner assets (2026-12-12): the text-free brand mark is the loading placeholder, and the
// supplied gold rosette is the premium badge.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/components/image/universal_image.dart';
import 'package:sangeet/components/premium/paid_crown_badge.dart';

void main() {
  test('the loading placeholder is the text-free brand mark', () {
    // Superseded the same day: the placeholder is now the composed watermark
    // (cream surface + brand-tinted mark held to the central 36%), because the raw
    // watermark is white-on-transparent and invisible on a light placeholder.
    expect(kArtworkPlaceholder, 'assets/images/cover_watermark.png');
    expect(File(kArtworkPlaceholder).existsSync(), isTrue);
    final image = File('lib/components/image/universal_image.dart').readAsStringSync();
    // Every placeholder path in that file must use the new constant, so no cover can
    // fall back to the old headset.
    expect(image.contains('Assets.images.placeholder.path'), isFalse);
  });

  testWidgets('the premium badge is the supplied rosette image', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(children: [PaidCrown(size: 40)]),
      ),
    );
    await tester.pump();
    final img = tester.widget<Image>(find.byType(Image));
    expect((img.image as AssetImage).assetName, 'assets/images/premium_badge.png');
  });

  testWidgets('the badge still appears ONLY for a paid track', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(children: [PaidCrownBadge(paid: false)]),
      ),
    );
    await tester.pump();
    expect(find.byType(Image), findsNothing);

    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(children: [PaidCrownBadge(paid: true)]),
      ),
    );
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
  });
}
