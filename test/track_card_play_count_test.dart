// Regression tests for the card's PLAY-COUNT pill (owner's round-5 item 10).
//
// The history matters here: the count was plumbed all the way from
// `_playCounts()` through `HomeTrackSection.playCounts` into
// `TrackCard.badgeText` - and then nothing painted it. On a device, Top Trending
// showed no count at all while every unit test still passed, because the tests
// only checked the wiring. These tests are deliberately about the PIXELS: the
// label has to be findable in the rendered tree.
//
// The other half of item 10 (the ORDER) is server logic and is covered by
// `server/test/trending-order.test.mjs`; this file covers the display.
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/collections/assets.gen.dart';
import 'package:sangeet/components/track_card/track_card.dart';
import 'package:sangeet/modules/settings/bhakti_color_scheme.dart';

const double _tile = 110;

Widget _harness(Widget child) {
  return Theme(
    data: ThemeData(
      radius: .5,
      iconTheme: const IconThemeProperties(),
      colorScheme: BhaktiColorSchemes.lightMaroon(),
      surfaceOpacity: .8,
      surfaceBlur: 10,
    ),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: const MediaQueryData(size: Size(360, 800)),
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: _tile, child: child),
        ),
      ),
    ),
  );
}

Widget _card({String? badgeText, bool locked = false}) {
  return TrackCard(
    width: _tile,
    imageUrl: Assets.images.placeholder.path,
    title: 'Muddu Muddu Maatalatho',
    titleLines: 2,
    locked: locked,
    badgeText: badgeText,
    onTap: () {},
    onPlay: () {},
  );
}

void main() {
  testWidgets('the play count is actually PAINTED on the cover',
      (tester) async {
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_harness(_card(badgeText: '45 plays')));

    expect(tester.takeException(), isNull);
    expect(
      find.text('45 plays'),
      findsOneWidget,
      reason: 'this is the assertion the missing paint would fail - the count '
          'was invisible on a device while every wiring test passed',
    );
  });

  testWidgets('a card without a count paints nothing extra', (tester) async {
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_harness(_card()));

    expect(tester.takeException(), isNull);
    expect(find.text('45 plays'), findsNothing);
    // No stray empty pill either.
    expect(find.textContaining('plays'), findsNothing);
  });

  testWidgets('the pill never changes the card height', (tester) async {
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_harness(_card()));
    final without = tester.getSize(find.byType(TrackCard)).height;

    await tester.pumpWidget(_harness(_card(badgeText: '1.2K plays')));
    final withBadge = tester.getSize(find.byType(TrackCard)).height;

    expect(
      withBadge,
      closeTo(without, 0.01),
      reason: 'the pill is an overlay on the cover; the card is sized from its '
          'text block, so a gap here would shift every shelf row',
    );
  });

  testWidgets('the pill and the paid crown appear together without overlapping',
      (tester) async {
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_harness(_card(badgeText: '37 plays', locked: true)));

    expect(tester.takeException(), isNull);
    expect(find.text('37 plays'), findsOneWidget);

    // The crown owns the top-right and the pill the top-left, so their rects must
    // not intersect - a paid track is exactly where both are shown.
    final pill = tester.getRect(find.text('37 plays'));
    final card = tester.getRect(find.byType(TrackCard));
    expect(
      pill.center.dx,
      lessThan(card.center.dx),
      reason: 'the pill belongs on the left half of the cover',
    );
    // The play-count pill moved to the BOTTOM-left when the premium ribbon took the
    // top-left corner (owner instruction, 2026-12-17); it still sits on the cover,
    // below the card's mid-line.
    expect(
      pill.center.dy,
      greaterThan(card.center.dy),
      reason: 'the pill sits at the bottom-left of the cover now',
    );
  });

  testWidgets('an empty count paints nothing rather than an empty pill',
      (tester) async {
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_harness(_card(badgeText: '')));

    expect(tester.takeException(), isNull);
    expect(find.text(''), findsNothing);
  });
}
