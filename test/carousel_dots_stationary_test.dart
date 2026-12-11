// The carousel dots must NOT travel with the banner (owner report, 2026-12-09).
//
// They used to be handed to each slide and painted inside it, so a swipe carried them
// along with the page. They now live in a band under the pager, so a drag must move
// the banner while the dots stay exactly where they are, changing only which dot is
// active.
//
// This is measured, not eyeballed: the test drags the REAL carousel and compares the
// dots' screen positions before and after.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/l10n/l10n.dart';
import 'package:sangeet/modules/home/sections/specials.dart';
import 'package:sangeet/modules/home/sections/specials_carousel.dart';

SangeetTrackObject _track(String id) => SangeetTrackObject.full(
      id: id,
      name: 'Track $id',
      externalUri: 'https://example.test/$id',
      artists: const [],
      durationMs: 1000,
      isrc: 'ISRC$id',
      explicit: false,
      album: SangeetSimpleAlbumObject(
        id: 'album-$id',
        name: 'Album',
        externalUri: 'https://example.test/album-$id',
        artists: const [],
        images: const [],
        albumType: SangeetAlbumType.album,
        releaseDate: '2026-12-01',
      ),
    );

HomeSpecial _special(String id, String title) => HomeSpecial(
      id: id,
      title: title,
      subtitle: 'subtitle',
      imageUrl: 'https://example.test/$id.webp',
      hasBanner: true,
      tracks: [_track('$id-1')],
    );

void main() {
  testWidgets('a drag moves the banner but NOT the dots', (tester) async {
    // A generous surface: the banner's copy block is laid out with real text metrics,\n    // and a small test surface makes the STOCK test font overflow it.\n    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          homeSpecialsProvider.overrideWithValue([
            _special('a', 'Alpha Shelf'),
            _special('b', 'Beta Shelf'),
          ]),
        ],
        child: ShadcnApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: L10n.all,
          home: const Scaffold(child: HomeSpecialsCarousel()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The dots exist and there are two of them.
    final dot1 = find.bySemanticsLabel('Show slide 1 of 2');
    final dot2 = find.bySemanticsLabel('Show slide 2 of 2');
    expect(dot1, findsOneWidget);
    expect(dot2, findsOneWidget);

    final dotsBefore = [tester.getTopLeft(dot1), tester.getTopLeft(dot2)];
    expect(find.text('Alpha Shelf'), findsOneWidget);

    // Drag the pager a long way - more than half a slide, so the page settles on
    // the second banner.
    await tester.fling(find.byType(PageView), const Offset(-450, 0), 1200);
    await tester.pumpAndSettle(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    // The BANNER changed...
    expect(find.text('Beta Shelf'), findsOneWidget);
    // ...but the dots did not move a single pixel.
    expect(tester.getTopLeft(dot1), dotsBefore[0]);
    expect(tester.getTopLeft(dot2), dotsBefore[1]);
  });

  testWidgets('the active dot follows the page', (tester) async {
    // A generous surface: the banner's copy block is laid out with real text metrics,\n    // and a small test surface makes the STOCK test font overflow it.\n    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          homeSpecialsProvider.overrideWithValue([
            _special('a', 'Alpha Shelf'),
            _special('b', 'Beta Shelf'),
            _special('c', 'Gamma Shelf'),
          ]),
        ],
        child: ShadcnApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: L10n.all,
          home: const Scaffold(child: HomeSpecialsCarousel()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Semantics dot(int i) =>
        tester.widget<Semantics>(find.bySemanticsLabel('Show slide $i of 3'));

    // First dot selected, the rest not.
    expect(dot(1).properties.selected, isTrue);
    expect(dot(2).properties.selected, isFalse);

    await tester.fling(find.byType(PageView), const Offset(-450, 0), 1200);
    await tester.pumpAndSettle(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    // The selection moved on the SAME dots - that is the whole point: only their
    // state changes, never their position.
    expect(dot(2).properties.selected, isTrue);
    expect(dot(1).properties.selected, isFalse);
  });

  test('the dots are NOT built inside the pager', () {
    // Structural guard: if the dot row were passed into a slide again, a swipe would
    // carry it with the banner, which is exactly the reported defect.
    final code = File(
      'lib/modules/home/sections/specials_carousel.dart',
    ).readAsStringSync();
    expect(
      code.contains('dots: dots'),
      isFalse,
      reason: 'a slide must not receive the dot row any more',
    );
    expect(
      code.contains('if (dots != null) dots,'),
      isTrue,
      reason: 'the dot row belongs to the carousel, under the pager',
    );
  });
}