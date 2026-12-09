// The NEW pennant and the "which items are new" data behind it
// (owner reference icon + request, 2026-12-09).
//
// Two things are pinned here:
//
//  1. the BADGE MATCHES THE REFERENCE. Its colours and geometry were measured from
//     the owner's 128x128 PNG (body #F91F3E, fold #A61C1C, chevron notch 26/123 of
//     the width, fold 106/123 across, body top 18/78 down). Those fractions are
//     asserted directly, so a future "tidy up" of the painter cannot quietly
//     redraw a different shape.
//  2. the 48-HOUR RULE. The window constant and the pure membership helpers are
//     tested, and the last group checks that the four surfaces actually ask.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/components/badges/new_badge.dart';
import 'package:sangeet/provider/new_arrivals/new_arrivals.dart';

Widget _harness(Widget child) => Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: const MediaQueryData(size: Size(360, 800)),
        child: Align(
          alignment: Alignment.topLeft,
          child: child,
        ),
      ),
    );

void main() {
  group('the badge matches the owner reference', () {
    test('colours are the sampled ones', () {
      expect(NewBadge.bodyColor, const Color(0xFFF91F3E));
      expect(NewBadge.foldColor, const Color(0xFFA61C1C));
    });

    test('geometry is the measured geometry', () {
      // 123 wide x 78 tall drawn bounds in the 128px reference.
      expect(NewBadge.aspectRatio, closeTo(123 / 78, 1e-9));
      // Body top edge: y=43 with the drawn box starting at y=25 -> 18 of 78.
      expect(NewBadge.bodyTopFraction, closeTo(18 / 78, 1e-9));
      // Chevron apex at the body's vertical centre: y=73 -> 48 of 78.
      expect(NewBadge.tipYFraction, closeTo(48 / 78, 1e-9));
      // Notch depth: the body starts at x=28, the apex at x=2 -> 26 of 123.
      expect(NewBadge.notchFraction, closeTo(26 / 123, 1e-9));
      // Fold's vertical edge at x=108, box starts at x=2 -> 106 of 123.
      expect(NewBadge.foldFraction, closeTo(106 / 123, 1e-9));
    });

    testWidgets('renders at the reference ratio and shows NEW', (tester) async {
      await tester.pumpWidget(_harness(const NewBadge(width: 48)));

      expect(tester.takeException(), isNull);
      expect(find.text('NEW'), findsOneWidget);

      final size = tester.getSize(find.byType(NewBadge));
      expect(size.width, 48);
      expect(size.height, closeTo(48 / NewBadge.aspectRatio, 0.01));
    });

    testWidgets('the label is announced to screen readers', (tester) async {
      await tester.pumpWidget(_harness(const NewBadge(width: 40)));

      // The badge is a picture; without a semantics label a screen-reader user
      // would never learn an item is new.
      final semantics = tester.getSemantics(find.byType(NewBadge));
      expect(semantics.label, contains('NEW'));
    });

    testWidgets('the label shrinks rather than overflowing a narrow badge',
        (tester) async {
      await tester.pumpWidget(_harness(const NewBadge(width: 22)));

      expect(tester.takeException(), isNull);
      expect(find.text('NEW'), findsOneWidget);
    });
  });

  group('the 48-hour rule', () {
    final now = DateTime.utc(2026, 12, 9, 12);

    test('47 hours ago is new, 49 hours ago is not', () {
      expect(
        NewArrivals.isWithinWindow(
          now.subtract(const Duration(hours: 47)).toIso8601String(),
          now,
        ),
        isTrue,
      );
      expect(
        NewArrivals.isWithinWindow(
          now.subtract(const Duration(hours: 49)).toIso8601String(),
          now,
        ),
        isFalse,
      );
    });

    test('exactly on the boundary counts as new', () {
      expect(
        NewArrivals.isWithinWindow(
          now.subtract(const Duration(hours: 48)).toIso8601String(),
          now,
        ),
        isTrue,
      );
    });

    test('a future timestamp is new, not an error', () {
      // Device and Supabase clocks can disagree by seconds; treating a slightly
      // future row as new is better than dropping its badge.
      expect(
        NewArrivals.isWithinWindow(
          now.add(const Duration(minutes: 5)).toIso8601String(),
          now,
        ),
        isTrue,
      );
    });

    test('missing or unparsable dates are never new', () {
      expect(NewArrivals.isWithinWindow(null, now), isFalse);
      expect(NewArrivals.isWithinWindow('', now), isFalse);
      expect(NewArrivals.isWithinWindow('not a date', now), isFalse);
    });

    test('the window is 48 hours', () {
      expect(NewArrivals.newWindow, const Duration(hours: 48));
    });
  });

  group('the payload', () {
    test('parses every set', () {
      final arrivals = NewArrivals.parse({
        'trackIds': ['t1', 't2'],
        'albumIds': ['a1'],
        'featuredIds': ['f1'],
        'specialIds': ['s1'],
      });

      expect(arrivals.isNewTrack('t1'), isTrue);
      expect(arrivals.isNewTrack('t2'), isTrue);
      expect(arrivals.isNewTrack('other'), isFalse);
      expect(arrivals.isNewAlbum('a1'), isTrue);
      expect(arrivals.isNewFeatured('f1'), isTrue);
      expect(arrivals.isNewSpecial('s1'), isTrue);
      expect(arrivals.isEmpty, isFalse);
    });

    test('a malformed body means nothing is new', () {
      for (final body in <Object?>[null, 'nope', 42, <Object>[]]) {
        expect(NewArrivals.parse(body).isEmpty, isTrue, reason: '$body');
      }
    });

    test('blank ids are dropped, not stored as empty keys', () {
      final arrivals = NewArrivals.parse({
        'trackIds': ['t1', '', '   ', null],
      });
      expect(arrivals.trackIds, {'t1'});
    });

    test('a missing key is an empty set, not an error', () {
      final arrivals = NewArrivals.parse({'trackIds': ['t1']});
      expect(arrivals.albumIds, isEmpty);
      expect(arrivals.isNewAlbum('anything'), isFalse);
    });

    test('null ids never match', () {
      const arrivals = NewArrivals(trackIds: {'t1'});
      expect(arrivals.isNewTrack(null), isFalse);
      expect(arrivals.isNewAlbum(null), isFalse);
    });
  });

  group('the four surfaces ask for the badge', () {
    test('track cards and album cards read the provider', () {
      final track =
          File('lib/components/track_card/home_track_card.dart').readAsStringSync();
      final album =
          File('lib/components/track_card/home_album_card.dart').readAsStringSync();

      expect(track.contains('newArrivalsValueProvider'), isTrue);
      expect(track.contains('isNewTrack'), isTrue);
      expect(album.contains('newArrivalsValueProvider'), isTrue);
      expect(album.contains('isNewAlbum'), isTrue);
    });

    test('carousel banners and deity chips read the provider', () {
      final carousel =
          File('lib/modules/home/sections/specials_carousel.dart').readAsStringSync();
      final chips = File(
        'lib/modules/home/sections/featured_playlist_chips.dart',
      ).readAsStringSync();

      expect(carousel.contains('isNewSpecial'), isTrue);
      expect(carousel.contains('NewBadge'), isTrue);
      expect(chips.contains('isNewFeatured'), isTrue);
      expect(chips.contains('NewBadge'), isTrue);
    });

    test('the server exposes the id sets and the app registers the route', () {
      final route = File(
        'lib/provider/server/routes/supabase_data.dart',
      ).readAsStringSync();
      final router = File('lib/provider/server/router.dart').readAsStringSync();

      for (final table in [
        'tracks',
        'albums',
        'featured_playlists',
        'specials',
      ]) {
        expect(
          route.contains("idsCreatedSince('$table'"),
          isTrue,
          reason: 'the $table ids must be collected',
        );
      }
      // 48 hours, computed from the publication timestamp.
      expect(route.contains('Duration(hours: 48)'), isTrue);
      expect(route.contains(".gte('created_at', since)"), isTrue);
      expect(
        router.contains('"/supabase/new-arrivals"'),
        isTrue,
        reason: 'the app can only read what the router serves',
      );
    });
  });
}
