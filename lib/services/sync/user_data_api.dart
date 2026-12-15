/// The client for the listening-data API (`/api/me/*`).
///
/// DESIGN NOTES
///   * Every call takes the Clerk session token from the caller; this class never
///     reads secure storage itself, so it stays testable and has one owner.
///   * Nothing here throws on a network failure. A sync that cannot reach the
///     server must leave the queue untouched and try again later - an exception
///     escaping into the player would break playback, which is the one thing this
///     feature must never do.
///   * The HTTP call is injectable so the request/response shape is unit-tested
///     without a server.
library;

import 'dart:convert';

import 'play_queue.dart';

/// One HTTP response, reduced to what the client needs.
class SyncResponse {
  final int status;
  final Object? body;

  const SyncResponse(this.status, this.body);

  bool get ok => status >= 200 && status < 300;
}

/// The transport: url, headers and body in, a [SyncResponse] out.
typedef SyncTransport = Future<SyncResponse> Function(
  String method,
  String path,
  Map<String, dynamic>? body,
);

class UserDataApi {
  final SyncTransport _send;

  const UserDataApi(this._send);

  /// Records the consent decision. Required before any other call will be
  /// accepted: the server answers 403 until this has said yes.
  Future<bool> setConsent(bool granted) async {
    final res = await _send('POST', '/api/me/consent', {'analytics': granted});
    if (!res.ok) return false;
    final body = res.body;
    return body is Map && body['analytics'] == true;
  }

  Future<bool> consentState() async {
    final res = await _send('GET', '/api/me/consent', null);
    if (!res.ok) return false;
    final body = res.body;
    return body is Map && body['analytics'] == true;
  }

  /// Uploads a batch of plays. Returns the ids the server confirmed, so the
  /// caller can drop exactly those from the queue and keep the rest.
  ///
  /// The server is idempotent per `playId`, so an ambiguous failure (a timeout
  /// after the write) is safe: the retry is a no-op, not a second count.
  Future<Set<String>> uploadPlays(List<PlayEvent> events) async {
    if (events.isEmpty) return <String>{};
    final res = await _send('POST', '/api/me/plays', {
      'events': [for (final event in events) event.toJson()],
    });
    if (!res.ok) return <String>{};
    // The server reports only a count; every id in the batch is now durable
    // because the endpoint writes each row before it answers.
    return {for (final event in events) event.playId};
  }

  /// Global play counts for a page of tracks.
  Future<Map<String, int>> playCounts(List<String> trackIds) async {
    if (trackIds.isEmpty) return <String, int>{};
    final res = await _send('POST', '/api/me/play-counts', {'trackIds': trackIds});
    if (!res.ok) return <String, int>{};
    final body = res.body;
    if (body is! Map || body['counts'] is! Map) return <String, int>{};
    final counts = <String, int>{};
    (body['counts'] as Map).forEach((key, value) {
      final parsed = value is num ? value.toInt() : int.tryParse('$value');
      if (parsed != null) counts['$key'] = parsed;
    });
    return counts;
  }

  /// This listener's own totals, for the My Bhakti screen.
  ///
  /// The endpoint is an aggregate (total plays, seconds, streak), not a per-track
  /// breakdown: My Bhakti shows the listener's overall numbers, and the per-track
  /// number on a card is the global one from [playCounts].
  Future<Map<String, dynamic>?> myStats() async {
    final res = await _send('GET', '/api/me/stats', null);
    if (!res.ok) return null;
    final body = res.body;
    if (body is Map) return body.cast<String, dynamic>();
    return null;
  }

  /// Sets a like. Returns true when the server accepted it.
  Future<bool> setLike(String trackId, bool liked) async {
    final res = await _send('POST', '/api/me/likes', {
      'trackId': trackId,
      'liked': liked,
    });
    return res.ok;
  }

  /// The account's liked track ids, most recently liked first. Empty when the
  /// request fails, the listener declined the analytics consent this endpoint is
  /// gated on, or nothing has been liked.
  ///
  /// Owner's round-5 item 18: the WRITE side already existed (`setLike` above,
  /// called from `likeTrack`/`unlikeTrack`), but nothing ever READ the account's
  /// likes back, so a second device or a reinstall showed an empty Liked Songs while
  /// the account held them.
  Future<List<String>> fetchLikes() async {
    final res = await _send('GET', '/api/me/likes', null);
    if (!res.ok) return const [];
    return parseLikedTrackIds(res.body);
  }

  /// Uploads many likes in ONE request, so enabling analytics can catch the account
  /// up with everything liked while consent was off (nothing is ever unliked here).
  Future<bool> setLikesBulk(List<String> trackIds) async {
    if (trackIds.isEmpty) return true;
    final res = await _send('POST', '/api/me/likes/bulk', {
      'trackIds': trackIds,
    });
    return res.ok;
  }

  /// The account's listening detail for the My Bhakti screen (item 20).
  Future<AccountListeningDetail?> myStatsDetail() async {
    final res = await _send('GET', '/api/me/stats/detail', null);
    if (!res.ok) return null;
    return parseStatsDetail(res.body);
  }

  /// Uploads the whole playlist set in one replace.
  Future<bool> replacePlaylists(List<Map<String, dynamic>> playlists) async {
    final res = await _send('PUT', '/api/me/playlists', {'playlists': playlists});
    return res.ok;
  }

  /// Uploads settings/queue state as opaque JSON.
    /// Reads the listener's optional contact phone, or null when unavailable.
  Future<({String countryCode, String phone})?> getPhone() async {
    final res = await _send('GET', '/api/me/phone', null);
    if (!res.ok) return null;
    final body = res.body;
    if (body is! Map) return null;
    return (
      countryCode: (body['countryCode'] ?? '+91').toString(),
      phone: (body['phone'] ?? '').toString(),
    );
  }

  /// Stores the optional contact phone. An empty [phone] clears it.
  Future<bool> setPhone({
    required String countryCode,
    required String phone,
  }) async {
    final res = await _send('PUT', '/api/me/phone', {
      'countryCode': countryCode,
      'phone': phone,
    });
    return res.ok;
  }
Future<bool> savePreferences(Map<String, dynamic> data) async {
    final res = await _send('PUT', '/api/me/preferences', {'data': data});
    return res.ok;
  }


}



/// The account's liked track ids from a `/api/me/likes` body: `{likes: [id, ...]}`
/// in the server's order (most recently liked first).
///
/// Pure, and deliberately forgiving: a missing/odd body yields an empty list rather
/// than throwing, because this feeds a restore that must never break the Library
/// screen. Duplicates and blank entries are dropped, and the result is bounded so a
/// runaway payload cannot make the restore unbounded.
List<String> parseLikedTrackIds(Object? body) {
  if (body is! Map) return const [];
  final raw = body['likes'];
  if (raw is! List) return const [];

  final out = <String>[];
  final seen = <String>{};
  for (final value in raw) {
    final id = value?.toString().trim() ?? '';
    if (id.isEmpty || !seen.add(id)) continue;
    out.add(id);
    if (out.length >= 2000) break;
  }
  return out;
}

/// One day's listening, as the account reports it.
typedef AccountListeningDay = ({String date, int plays, int seconds});

/// One track's listening, as the account reports it.
typedef AccountListeningTrack = ({String trackId, int plays, int seconds});

/// The account's listening detail, aggregated server-side from `track_plays`.
///
/// Owner's round-5 item 20: the My Bhakti screen must show the ACCOUNT's data for
/// the signed-in listener, not only what this device happens to remember.
class AccountListeningDetail {
  final int totalPlays;
  final int totalSeconds;
  final int distinctTracks;
  final int activeDays;
  final List<AccountListeningDay> daily;
  final List<AccountListeningTrack> topTracks;

  const AccountListeningDetail({
    required this.totalPlays,
    required this.totalSeconds,
    required this.distinctTracks,
    required this.activeDays,
    required this.daily,
    required this.topTracks,
  });
}

/// Parses `/api/me/stats/detail`.
///
/// Pure and defensive: this feeds a screen that must never break, so anything
/// missing becomes a zero/an empty list and a body that is not a map returns null
/// (meaning "the account has nothing to contribute", not "error"). Negative numbers
/// are clamped to 0 rather than shown as a negative count.
AccountListeningDetail? parseStatsDetail(Object? body) {
  if (body is! Map) return null;

  int asInt(Object? value) {
    final n = value is num ? value.toInt() : int.tryParse('${value ?? ''}');
    return (n ?? 0) < 0 ? 0 : (n ?? 0);
  }

  String asKey(Object? value) => value?.toString().trim() ?? '';

  final daily = <AccountListeningDay>[];
  final rawDaily = body['daily'];
  if (rawDaily is List) {
    for (final row in rawDaily) {
      if (row is! Map) continue;
      final date = asKey(row['date']);
      if (date.isEmpty) continue;
      daily.add((
        date: date,
        plays: asInt(row['plays']),
        seconds: asInt(row['seconds']),
      ));
    }
  }

  final topTracks = <AccountListeningTrack>[];
  final rawTop = body['topTracks'];
  if (rawTop is List) {
    for (final row in rawTop) {
      if (row is! Map) continue;
      final trackId = asKey(row['trackId']);
      if (trackId.isEmpty) continue;
      topTracks.add((
        trackId: trackId,
        plays: asInt(row['plays']),
        seconds: asInt(row['seconds']),
      ));
    }
  }

  return AccountListeningDetail(
    totalPlays: asInt(body['totalPlays']),
    totalSeconds: asInt(body['totalSeconds']),
    distinctTracks: asInt(body['distinctTracks']),
    activeDays: asInt(body['activeDays']),
    daily: daily,
    topTracks: topTracks,
  );
}

/// Decodes a JSON body without throwing.
Object? decodeBody(String raw) {
  if (raw.isEmpty) return null;
  try {
    return jsonDecode(raw);
  } catch (_) {
    return null;
  }
}
