// The "push Newest Arrivals tracks to the end" rule (owner request, 2026-12-09).
//
// Newest Arrivals is chronological, newest first, with an existing admin arrangement
// that lifts a track to the FRONT (`tracks.featured_order`). The owner asked for the
// mirror: the admin can select tracks and move them to the LAST of that list.
//
// The rule is a pure function over the shelf and the admin's id list, so it is tested
// here without a server, a provider or a catalogue: whatever the admin stores, this is
// what the shelf does with it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/provider/home_tracks/home_tracks.dart';
import 'package:sangeet/provider/home_tracks/newest_pushed_last.dart';

/// Minimal track: the rule reads `id`, `name`, the album's release date and - for
/// full tracks - the featured order.
SangeetTrackObject _track(
  String id, {
  String? releaseDate,
  String name = 'Track',
}) {
  return SangeetTrackObject.full(
    id: id,
    name: name,
    externalUri: 'https://example.test/$id',
    artists: const [],
    durationMs: 1000,
    isrc: 'ISRC',
    explicit: false,
    album: SangeetSimpleAlbumObject(
      id: 'album-$id',
      name: 'Album',
      externalUri: 'https://example.test/album-$id',
      artists: const [],
      images: const [],
      albumType: SangeetAlbumType.album,
      releaseDate: releaseDate,
    ),
  );
}
List<String> _ids(List<SangeetTrackObject> tracks) =>
    tracks.map((t) => t.id).toList();

void main() {
  group('without a pushed list the shelf is chronological, newest first', () {
    test('newest release date first', () {
      final tracks = [
        _track('old', releaseDate: '2025-01-01'),
        _track('new', releaseDate: '2026-12-01'),
        _track('mid', releaseDate: '2026-06-01'),
      ];

      expect(_ids(orderNewestArrivals(tracks, const [])), ['new', 'mid', 'old']);
    });

    test('equal dates fall back to the name, so the order is stable', () {
      final tracks = [
        _track('b', releaseDate: '2026-12-01', name: 'Bravo'),
        _track('a', releaseDate: '2026-12-01', name: 'Alpha'),
      ];

      expect(_ids(orderNewestArrivals(tracks, const [])), ['a', 'b']);
    });

    test('a missing date sorts last', () {
      final tracks = [
        _track('nodate'),
        _track('dated', releaseDate: '2020-01-01'),
      ];

      expect(_ids(orderNewestArrivals(tracks, const [])), ['dated', 'nodate']);
    });
  });

  group('a pushed track moves to the END', () {
    test('the newest track is demoted below everything else', () {
      final tracks = [
        _track('newest', releaseDate: '2026-12-09'),
        _track('mid', releaseDate: '2026-06-01'),
        _track('old', releaseDate: '2025-01-01'),
      ];

      // This is the owner's exact ask: pick a track out of the chronological list and
      // put it at the last of the list.
      expect(
        _ids(orderNewestArrivals(tracks, const ['newest'])),
        ['mid', 'old', 'newest'],
      );
    });

    test('several pushed tracks keep the ADMIN order among themselves', () {
      final tracks = [
        _track('a', releaseDate: '2026-12-09'),
        _track('b', releaseDate: '2026-12-08'),
        _track('c', releaseDate: '2026-12-07'),
      ];

      // The admin's list says c then a, so the shelf ends with c then a.
      expect(
        _ids(orderNewestArrivals(tracks, const ['c', 'a'])),
        ['b', 'c', 'a'],
      );
    });

    test('a track that is not in the catalogue is simply ignored', () {
      final tracks = [
        _track('a', releaseDate: '2026-12-09'),
        _track('b', releaseDate: '2026-12-08'),
      ];

      expect(
        _ids(orderNewestArrivals(tracks, const ['gone', 'b'])),
        ['a', 'b'],
      );
    });

    test('an empty catalogue and an empty list do not throw', () {
      expect(orderNewestArrivals(const [], const []), isEmpty);
      expect(
        orderNewestArrivals([_track('a', releaseDate: '2026-01-01')], const []),
        hasLength(1),
      );
    });
  });

  group('the pushed list wins over the featured order', () {
    test('a featured track that was pushed to the end stays at the end', () {
      final featured = SangeetTrackObject.full(
        id: 'featured',
        name: 'Featured',
        externalUri: 'https://example.test/featured',
        artists: const [],
        durationMs: 1000,
        isrc: 'ISRCFEATURED',
        explicit: false,
        featuredOrder: 1,
        album: SangeetSimpleAlbumObject(
          id: 'album-f',
          name: 'Album',
          externalUri: 'https://example.test/album-f',
          artists: const [],
          images: const [],
          albumType: SangeetAlbumType.album,
          releaseDate: '2026-12-09',
        ),
      );
      final tracks = [
        featured,
        _track('plain', releaseDate: '2025-01-01'),
      ];

      // Featured order alone would put `featured` first...
      expect(_ids(orderNewestArrivals(tracks, const [])), ['featured', 'plain']);
      // ...but an explicit push to the end overrules it.
      expect(
        _ids(orderNewestArrivals(tracks, const ['featured'])),
        ['plain', 'featured'],
      );
    });
  });

  group('the payload', () {
    test('parses the admin list in order', () {
      expect(
        parseNewestPushedLast({
          'ids': ['t2', 't1'],
        }),
        ['t2', 't1'],
      );
    });

    test('drops blanks and duplicates, first occurrence wins', () {
      expect(
        parseNewestPushedLast({
          'ids': [' t1 ', '', null, 't1', 't2'],
        }),
        ['t1', 't2'],
      );
    });

    test('a malformed body means nothing is pushed', () {
      for (final body in <Object?>[null, 'nope', 7, <Object>[]]) {
        expect(parseNewestPushedLast(body), isEmpty, reason: '$body');
      }
      expect(parseNewestPushedLast({'ids': 'nope'}), isEmpty);
    });
  });

  group('the wiring exists', () {
    final shelf =
        File('lib/provider/home_tracks/home_tracks.dart').readAsStringSync();
    final route =
        File('lib/provider/server/routes/supabase_data.dart').readAsStringSync();
    final router = File('lib/provider/server/router.dart').readAsStringSync();
    final admin = File('server/admin.html').readAsStringSync();
    final server = File('server/app.js').readAsStringSync();

    test('the shelf reads the pushed list', () {
      expect(shelf.contains('newestPushedLastProvider'), isTrue);
      expect(shelf.contains('orderNewestArrivals('), isTrue);
    });

    test('the app server serves it and the router exposes it', () {
      expect(route.contains('newest_arrivals_pushed_last'), isTrue);
      expect(route.contains('getNewestOrder'), isTrue);
      expect(router.contains('"/supabase/newest-order"'), isTrue);
    });

    test('the admin can write and read it', () {
      expect(server.contains("'/api/admin/newest-last'"), isTrue);
      expect(admin.contains('pushNewestLast'), isTrue);
      expect(admin.contains('saveNewestLast'), isTrue);
      // One key, shared by the writer and the reader.
      expect(server.contains('newest_arrivals_pushed_last'), isTrue);
      expect(route.contains('newest_arrivals_pushed_last'), isTrue);
    });
  });
}
