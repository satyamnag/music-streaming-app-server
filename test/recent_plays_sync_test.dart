// The client half of "Recently Played from the account" (round-5 items 11/12).
//
// The screen falls back to these ids when the device has no local history, so the
// parse and the request shape are pinned here rather than discovered on a device.
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/services/history/recent_plays_sync.dart';

void main() {
  group('parseRecentTrackIds', () {
    test('keeps the server order, which is the playback order', () {
      expect(
        parseRecentTrackIds(
          '{"trackIds":["c","a","b"],"plays":[{"trackId":"c"}]}',
        ),
        ['c', 'a', 'b'],
      );
    });

    test('drops blanks, non-strings and duplicates', () {
      expect(
        parseRecentTrackIds(
          '{"trackIds":["a","","a","  ",null,"b","b"]}',
        ),
        ['a', 'b'],
      );
    });

    test('a malformed body yields an empty list, never a throw', () {
      expect(parseRecentTrackIds('not json'), isEmpty);
      expect(parseRecentTrackIds(''), isEmpty);
      expect(parseRecentTrackIds('[]'), isEmpty);
      expect(parseRecentTrackIds('{"trackIds":"nope"}'), isEmpty);
      expect(parseRecentTrackIds('{}'), isEmpty);
    });

    test('never exceeds the client cap', () {
      final ids = List.generate(maxRecentPlays + 25, (i) => 't$i');
      final body = '{"trackIds":[${ids.map((e) => '"$e"').join(',')}]}';
      expect(parseRecentTrackIds(body).length, maxRecentPlays);
    });
  });

  group('RecentPlaysSync.fetch', () {
    tearDown(() => RecentPlaysSync.transportOverride = null);

    test('asks for the account endpoint with a limit and returns its ids', () async {
      String? seenPath;
      RecentPlaysSync.transportOverride = (method, path, token, body) async {
        expect(method, 'GET');
        expect(token, isNotNull);
        seenPath = path;
        return (status: 200, body: '{"trackIds":["x","y"]}');
      };

      final ids = await RecentPlaysSync.instance.fetch(limit: 12);
      expect(ids, ['x', 'y']);
      expect(seenPath, contains('/api/me/recent-plays'));
      expect(seenPath, contains('limit=12'));
    });

    test('a non-2xx response is treated as "no history", not an error', () async {
      RecentPlaysSync.transportOverride =
          (method, path, token, body) async => (status: 503, body: '{}');
      expect(await RecentPlaysSync.instance.fetch(), isEmpty);
    });

    test('with no API base it returns empty instead of attempting a request',
        () async {
      // The production guard: an offline/unconfigured build must not try to
      // reach anything. No seam is installed here on purpose - this exercises the
      // real `_send`, whose own transport errors are caught and reported (the test
      // seam deliberately sits OUTSIDE that catch so a bad assertion in a test
      // cannot be swallowed into a false pass).
      expect(await RecentPlaysSync.instance.fetch(), isEmpty);
    });

    test('a request for more than the cap is clamped, not sent as asked', () async {
      String? seenPath;
      RecentPlaysSync.transportOverride = (method, path, token, body) async {
        seenPath = path;
        return (status: 200, body: '{"trackIds":[]}');
      };
      await RecentPlaysSync.instance.fetch(limit: 9999);
      expect(seenPath, contains('limit=$maxRecentPlays'));
    });
  });
}
