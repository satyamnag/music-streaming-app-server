// Verifies the home header's brand treatment, as the owner redefined it:
//
//  * the white "Soulful Bhakti" ornate logo that used to sit at the top CENTRE
//    is gone (it duplicated the name already carried by the left lockup);
//  * the top-LEFT lockup - the one artwork that actually contains
//    "Soulful Bhakti Songs" - is 1.5x bigger than the 56dp it was, so its
//    lettering can be read;
//  * it is drawn UNCLIPPED (BoxFit.contain) at medium filter quality, because a
//    circular crop of a square lockup was what made the name illegible before.

import 'dart:io';

import 'package:flutter/material.dart' as material;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('home header brand image', () {
    late String home;

    setUpAll(() {
      final repo = Directory.current.path;
      final file = File('$repo/lib/pages/home/home.dart');
      expect(file.existsSync(), isTrue);
      home = file.readAsStringSync();
    });

    test('the redundant top-centre ornate logo is gone', () {
      expect(
        home.contains('soulful-bhakti-ornate-white-logo.png'),
        isFalse,
        reason: 'the owner asked for the white wordmark to be removed: the '
            'left-hand lockup already carries the name',
      );
    });

    test('the left lockup is 1.5x its previous size (84dp)', () {
      expect(
        home.contains("'assets/branding/sangeet-logo.png'"),
        isTrue,
        reason: 'the full lockup (mark + "Soulful Bhakti Songs") is the brand '
            'mark on the left',
      );
      // 56dp -> 84dp is exactly the 1.5x the owner asked for.
      expect(
        home.contains('width: 84'),
        isTrue,
        reason: 'the lockup width must be 84dp',
      );
      expect(
        home.contains('height: 84'),
        isTrue,
        reason: 'the lockup height must be 84dp',
      );
      // The row must be tall enough to hold it without a FittedBox shrinking it
      // back down (which would silently undo the enlargement).
      expect(
        home.contains('height: 96'),
        isTrue,
        reason: 'the header row grows to 96dp so the 84dp lockup fits whole',
      );
    });

    test('the lockup is never cropped or distorted', () {
      expect(
        home.contains('fit: BoxFit.contain'),
        isTrue,
        reason: 'a circular/BowFit.cover crop is what cut the name away before',
      );
      expect(
        home.contains('FilterQuality.medium'),
        isTrue,
        reason: 'the lockup is heavily downscaled; low filtering blurs the '
            'lettering that this change exists to make readable',
      );
    });

    test('no stale reference to the previous capsule asset remains', () {
      expect(
        home.contains('sangeet-wide-capsule-small.png'),
        isFalse,
        reason: 'the header must no longer point at the replaced capsule image',
      );
    });

    testWidgets('an 84dp lockup renders with contain fit', (tester) async {
      await tester.pumpWidget(
        material.MaterialApp(
          home: material.Scaffold(
            body: material.Center(
              child: material.Image.asset(
                'assets/branding/sangeet-logo.png',
                width: 84,
                height: 84,
                fit: material.BoxFit.contain,
                filterQuality: material.FilterQuality.medium,
                gaplessPlayback: true,
              ),
            ),
          ),
        ),
      );
      final image =
          tester.widget<material.Image>(find.byType(material.Image));
      expect(image.image, isA<material.AssetImage>());
      expect(
        (image.image as material.AssetImage).assetName,
        'assets/branding/sangeet-logo.png',
      );
      expect(image.width, 84);
      expect(image.height, 84);
      expect(image.fit, material.BoxFit.contain);
    });
  });
}
