import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shelf/shelf.dart';
import 'package:supabase/supabase.dart';
import 'package:sangeet/collections/env.dart';
import 'package:sangeet/modules/monetization/premium_access.dart';
import 'package:sangeet/models/database/database.dart';
import 'package:sangeet/provider/database/database.dart';
import 'package:sangeet/services/catalog_cache/catalog_cache.dart';
import 'package:sangeet/services/sourced_track/r2_url.dart';

/// How long catalogue data may be served from the cache before it is refreshed.
///
/// The cache is stale-while-revalidate (see [CatalogCache]), so this is not a
/// delay a reader waits through: the stale copy is returned immediately and the
/// fresh one replaces it in the background for the next request. Two minutes
/// keeps an admin's edit visible within one browsing session while a screen
/// still paints in milliseconds.
const _catalogueTtl = Duration(minutes: 2);

/// Per-track facts that do not change once a track is uploaded (its lyrics and
/// its storage path). Held far longer because there is nothing to refresh.
const _trackFactTtl = Duration(minutes: 30);

/// The `tracks` columns the list endpoints actually consume.
///
/// This is a deliberate projection rather than `select('*')`. `_trackToJson` -
/// the only consumer of these rows - never reads the `synced_lyrics*` columns
/// (they are fetched per track by [getLyrics]), yet `select('*')` shipped them
/// with every row: measured against the live table that is 563 KB versus 323 KB
/// for the same 100 tracks, i.e. 43% of the payload was text no screen on this
/// path can use. Dropping them changes no response field and no behaviour; it
/// only stops paying for data that is discarded.
const _trackListColumns =
    'id,title,artist_names,album,album_id,duration,thumbnail,storage_path,'
    'status,language,tags,created_at,featured_order,karaoke_storage_path,'
    // The FULL-LENGTH ringtone MP3 (migration 066) travels with the list now, next to
    // the short clip, so the player can decide whether the custom-ringtone action is
    // available WITHOUT a per-track round trip (2026-12-11).
    'ringtone_storage_path,ringtone_source_storage_path,'
    'plain_lyrics,plain_lyrics_en,plain_lyrics_hi,plain_lyrics_en_tr,'
    'plain_lyrics_hi_tr,'
    'card_bg_color,card_text_color,miniplayer_bg_color';

/// Publishes `id -> storage_path` for [rows] so the stream resolver can build a
/// playback URL without its own round trip (see
/// `lib/services/sourced_track/direct_supabase.dart`). The paths are already in
/// these rows; this only stops the app re-querying one row at a time for what
/// it just downloaded in bulk.
void _indexStoragePaths(List<Map<String, dynamic>> rows) {
  final paths = <String, String>{};
  for (final row in rows) {
    final id = row['id']?.toString();
    final path = row['storage_path']?.toString();
    if (id == null || id.isEmpty || path == null || path.isEmpty) continue;
    paths[id] = path;
  }
  CatalogCache.instance.rememberStoragePaths(paths);
}

final supabaseClientProvider = Provider((ref) {
  return SupabaseClient(
    Env.supabaseUrl,
    Env.supabaseAnonKey,
    headers: {'X-Client-Info': 'sangeet-dart-server@1.0.0'},
  );
});

const _defaultUser = {
  'id': 'supabase',
  'name': 'Songs',
  'images': [],
  'externalUri': '',
};

/// Artist whose auto-generated per-artist playlist is not shown. It is the
/// studio/artist behind every track, so a dedicated playlist adds no value.
const _hiddenArtistName = 'Dr. Sri Ramakantha Rao Chakalakonda';

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// Formats a "YYYY-MM" key as "Month, YY" (e.g. "2026-08" -> "August, 26").
String _monthPlaylistName(String key) {
  final parts = key.split('-');
  if (parts.length != 2) return key;
  final month = int.tryParse(parts[1]) ?? 0;
  if (month < 1 || month > 12) return key;
  final year = parts[0];
  return '${_monthNames[month - 1]}, ${year.length >= 2 ? year.substring(year.length - 2) : year}';
}

/// Returns a "YYYY-MM" key derived from an ISO `created_at` string.
String monthsKey(String iso) {
  return iso.length >= 7 ? iso.substring(0, 7) : iso;
}

/// Stable, URL-safe album identifier derived from the album name so every
/// track that belongs to the same album shares the same id (this is what lets
/// the home "Albums" section group songs by album).
String _albumId(String albumName) {
  final trimmed = albumName.trim();
  if (trimmed.isEmpty) return 'album-unknown';
  final slug = trimmed
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return slug.isEmpty ? 'album-unknown' : 'album-$slug';
}

Map<String, dynamic> _trackToJson(Map<String, dynamic> t) {
  final rawArtists = t['artist_names'] as List<dynamic>?;
  final artists = rawArtists
          ?.map((name) => {
                'id': name
                    .toString()
                    .toLowerCase()
                    .replaceAll(RegExp(r'\s+'), '-'),
                'name': name,
                'externalUri': '',
                'images': null,
              })
          .toList() ??
      [];
  final releaseDate = t['created_at']?.toString();
  final albumRaw = t['album']?.toString().trim() ?? '';
  final albumName =
      albumRaw.isNotEmpty ? albumRaw : (t['title'] ?? '').toString();
  return {
    'id': t['id'],
    'name': t['title'],
    'externalUri': '',
    'artists': artists,
    'status': t['status'] ?? 'free',
    'language': t['language'],
    // Admin-authored tags (comma-separated), used by the home "Specials"
    // shelves to group tracks by deity/theme alongside name matching.
    'tags': t['tags'],
    // Admin-configurable card colors (null = use the app's default theme).
    'cardBgColor': t['card_bg_color'],
    'cardTextColor': t['card_text_color'],
    // Admin-configurable MINI PLAYER background for this track (null = keep the
    // theme's own surface). A separate column from the card colors above: this
    // paints the bar at the bottom of the screen while the track plays.
    'miniplayerBgColor': t['miniplayer_bg_color'],
    'album': {
      'id': _albumId(albumName),
      'name': albumName,
      'externalUri': '',
      'artists': artists,
      'images': t['thumbnail'] != null
          ? [
              {'url': t['thumbnail'], 'width': 300, 'height': 300}
            ]
          : [],
      'albumType': 'album',
      'releaseDate': releaseDate,
    },
    'durationMs': (t['duration'] ?? 0) * 1000,
    'isrc': '',
    'explicit': false,
    'featuredOrder': t['featured_order'],
    'karaokeStoragePath': t['karaoke_storage_path'],
    'ringtoneStoragePath': t['ringtone_storage_path'],
    // The full-length source the custom-ringtone builder cuts from. The short clip
    // above is no longer settable on its own (owner, 2026-12-09), so THIS is the
    // field that says a ringtone can be made at all.
    'ringtoneSourceStoragePath': t['ringtone_source_storage_path'],
    'plainLyrics': t['plain_lyrics'],
    'plainLyricsEn': t['plain_lyrics_en'],
    'plainLyricsHi': t['plain_lyrics_hi'],
    'plainLyricsEnTr': t['plain_lyrics_en_tr'],
    'plainLyricsHiTr': t['plain_lyrics_hi_tr'],
  };
}

class ServerSupabaseDataRoutes {
  final Ref ref;
  ServerSupabaseDataRoutes(this.ref);

  Future<SupabaseClient> get _supabase async {
    try {
      return ref.read(supabaseClientProvider);
    } catch (e) {
      // Lazy fallback if provider fails
      return SupabaseClient(
        Env.supabaseUrl,
        Env.supabaseAnonKey,
        headers: {'X-Client-Info': 'sangeet-dart-server@1.0.0'},
      );
    }
  }

  /// Global per-track play counts from the shared `song_plays` table.
  /// Returns an empty map when the table isn't reachable so the UI always
  /// degrades gracefully (covers fall back to the first available track).
  ///
  /// Cached: the query scans the whole `song_plays` table and that table only
  /// grows, so re-running it on every screen (it is read by the home shelves,
  /// album covers and the playlists row) was the single cheapest win available.
  /// A failed fetch is deliberately NOT cached - it propagates out of the cache
  /// and is swallowed here, exactly as before, so a transient error cannot pin
  /// an empty result in place.
  Future<Map<String, int>> _playCounts() async {
    try {
      return await CatalogCache.instance.intMap(
        'song-play-counts',
        ttl: _catalogueTtl,
        fetch: () async {
          final sb = await _supabase;
          final rows = await sb.from('song_plays').select('track_id');
          final counts = <String, int>{};
          for (final row in rows) {
            final id = row['track_id']?.toString();
            if (id == null || id.isEmpty) continue;
            counts[id] = (counts[id] ?? 0) + 1;
          }

          // Admin "trending bonus" (migration 064, owner's round-5 item 10).
          //
          // The owner replaced PINNING with "add extra play count to a track so it
          // ranks higher". The bonus therefore belongs in THIS map: it is the one
          // number the app ranks Top Trending by AND shows as the play count, so
          // doing it here keeps the order and the displayed number consistent
          // instead of sorting by a value the listener cannot see.
          //
          // Defensive by design: if the column does not exist yet (migration not
          // run) the read throws, is caught, and ranking falls back to real plays
          // alone - exactly the behaviour before this change.
          try {
            final trackRows =
                await sb.from('tracks').select('id, trending_bonus');
            for (final row in trackRows) {
              final bonus = (row['trending_bonus'] as num?)?.toInt() ?? 0;
              if (bonus <= 0) continue;
              final id = row['id']?.toString();
              if (id == null || id.isEmpty) continue;
              counts[id] = (counts[id] ?? 0) + bonus;
            }
          } catch (_) {
            // Migration 064 not applied: rank by real play count only.
          }

          return counts;
        },
      );
    } catch (_) {
      return const {};
    }
  }

  /// Returns a cover image for a playlist/album: the thumbnail of its most
  /// played track (per [playCounts]). Falls back to the first track that has
  /// a thumbnail, or null when no track has one.
  List<Map<String, dynamic>> _coverImagesFor(
    List<Map<String, dynamic>> tracks,
    Map<String, int> playCounts,
  ) {
    if (tracks.isEmpty) return const [];
    final withThumb = tracks.where((t) => t['thumbnail'] != null).toList();
    if (withThumb.isEmpty) return const [];
    withThumb.sort((a, b) {
      final cmp = (playCounts[b['id']?.toString()] ?? 0)
          .compareTo(playCounts[a['id']?.toString()] ?? 0);
      if (cmp != 0) return cmp;
      return a['title'].toString().compareTo(b['title'].toString());
    });
    final best = withThumb.first;
    return [
      {'url': best['thumbnail'], 'width': 300, 'height': 300},
    ];
  }

  Future<List<Map<String, dynamic>>> _fetchAllTracks({int limit = 500}) async {
    // PAGED, so the cap can never silently drop the newest tracks.
    //
    // The query orders `created_at` ASCENDING and used to take a flat limit of 100
    // rows. Once the catalogue passed 100 tracks (it is 105 as of 2026-12-16) the
    // OLDEST 100 were returned and the newest ones - including the freshly published
    // "Margasira Maasa Manchi Rojulu" - never reached the app at all, which is why it
    // did not appear in Newest Arrivals. Order is unchanged (featured first, then
    // oldest first); pages of 100 are read until the limit is met or the table ends.
    final rows = await CatalogCache.instance.rows(
      'catalogue-tracks-$limit',
      ttl: _catalogueTtl,
      fetch: () async {
        final sb = await _supabase;
        const pageSize = 100;
        final all = <Map<String, dynamic>>[];
        for (var offset = 0; offset < limit; offset += pageSize) {
          final raw = await sb
              .from('tracks')
              .select(_trackListColumns)
              .order('featured_order', ascending: true, nullsFirst: false)
              .order('created_at', ascending: true)
              .range(offset, offset + pageSize - 1);
          final page = (raw as List<dynamic>).cast<Map<String, dynamic>>();
          all.addAll(page);
          if (page.length < pageSize) break;
        }
        return all;
      },
    );
    // Indexed on every path, cached or not: a cache hit still has the paths,
    // and warming playback must not depend on which path served the rows.
    _indexStoragePaths(rows);
    return rows;
  }

  /// GET /supabase/tracks
  Future<Response> getTracks(Request request) async {
    try {
      final tracks = await _fetchAllTracks(limit: 500);
      final items = tracks.map(_trackToJson).toList();
      return Response.ok(
        jsonEncode({
          'items': items,
          'limit': 100,
          'nextOffset': null,
          'total': items.length,
          'hasMore': false,
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/track-wallpapers/<id>
  ///
  /// The admin-uploaded phone wallpapers for ONE track (migration 060), as
  /// `{items: [{id, url, width, height}]}` with a ready-to-load CDN URL.
  ///
  /// Fetched ON DEMAND when the wallpaper sheet opens, never as part of the
  /// catalogue: wallpapers are large images and most tracks will have none, so
  /// putting them in the home payload would make every listener pay for a feature
  /// they have not opened.
  ///
  /// `storage_path` is the R2 object key, and the URL is built here with the same
  /// `r2StreamUrl` helper audio uses, so there is one URL convention in the app.
  /// A missing table or a failed read answers 200 with an empty list: the sheet
  /// then simply does not appear, which is the same state as "no wallpapers yet".
  Future<Response> getTrackWallpapers(Request request, String id) async {
    try {
      final sb = await _supabase;
      final rows = await sb
          .from('track_wallpapers')
          .select('id, storage_path, width, height')
          .eq('track_id', id)
          .order('sort_order', ascending: true)
          .order('created_at', ascending: true);
      final items = <Map<String, dynamic>>[];
      for (final row in (rows as List<dynamic>)) {
        final map = Map<String, dynamic>.from(row as Map);
        final key = map['storage_path']?.toString() ?? '';
        final url = r2StreamUrl(key);
        if (url == null) continue;
        items.add({
          'id': map['id']?.toString(),
          'url': url,
          'width': (map['width'] as num?)?.toInt() ?? 0,
          'height': (map['height'] as num?)?.toInt() ?? 0,
        });
      }
      return Response.ok(
        jsonEncode({'items': items}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      // A missing table (migration 060 not applied) or a transient read error is
      // NOT an error the player should ever surface: it just means no wallpapers.
      return Response.ok(
        jsonEncode({'items': const []}),
        headers: {'content-type': 'application/json'},
      );
    }
  }

  /// GET /supabase/track-info/<id>
  ///
  /// The facts the app's (i) dialog shows for ONE track: its title, its duration
  /// in seconds, when it was released, its YouTube link, the channel that
  /// published it, and the writer/composer credits.
  ///
  /// ## Why a per-track route instead of fields on the catalogue
  /// The catalogue is fetched as a whole and cached; these five strings are only
  /// ever read when a listener taps (i) on a single track. Carrying them in the
  /// catalogue payload would add ~40 fields of mostly-empty text to every row of
  /// every fetch for a dialog nobody has opened. Fetching one row on demand keeps
  /// that cost where it belongs.
  ///
  /// ## Migration tolerance
  /// The five informational columns come from `server/migrations/059_track_info.sql`.
  /// If that migration has not been applied yet, selecting them fails, so this
  /// retries with only the columns that have always existed: the dialog then
  /// simply has no rows for the new fields instead of the (i) button breaking.
  /// That is what lets the app ship before or after the migration in either
  /// order.
  Future<Response> getTrackInfo(Request request, String id) async {
    try {
      final sb = await _supabase;
      Map<String, dynamic>? row;
      var hasInfoColumns = true;
      try {
        final raw = await sb
            .from('tracks')
            .select('title,duration,created_at,released_on,youtube_url,'
                'channel_name,writer,composer')
            .eq('id', id)
            .maybeSingle();
        row = raw == null ? null : Map<String, dynamic>.from(raw);
      } catch (_) {
        // Migration 059 not applied: fall back to the base columns.
        hasInfoColumns = false;
        final raw = await sb
            .from('tracks')
            .select('title,duration,created_at')
            .eq('id', id)
            .maybeSingle();
        row = raw == null ? null : Map<String, dynamic>.from(raw);
      }
      if (row == null) {
        return Response.notFound('{"error":"Track not found"}');
      }
      String? text(Object? value) {
        final s = value?.toString().trim();
        return (s == null || s.isEmpty) ? null : s;
      }

      return Response.ok(
        jsonEncode({
          'id': id,
          'title': text(row['title']),
          // Seconds, exactly as stored: the dialog already renders a human
          // duration from the track object, so this is the raw catalogue number
          // the admin edits ("Duration (s)").
          'durationSeconds': (row['duration'] as num?)?.toInt(),
          // `created_at` is the upload date, which is what the dialog showed as
          // "Released" before this column existed. Kept as the fallback.
          'createdAt': text(row['created_at']),
          'releasedOn': hasInfoColumns ? text(row['released_on']) : null,
          'youtubeUrl': hasInfoColumns ? text(row['youtube_url']) : null,
          'channelName': hasInfoColumns ? text(row['channel_name']) : null,
          'writer': hasInfoColumns ? text(row['writer']) : null,
          'composer': hasInfoColumns ? text(row['composer']) : null,
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/lyrics/<id>
  ///
  /// Returns the plain lyrics and the multi-language synced (LRC) lyrics
  /// stored for a track in the tracks table:
  /// `{lyrics, synced_lyrics, synced_lyrics_en, synced_lyrics_hi,
  /// synced_lyrics_en_tr, synced_lyrics_hi_tr}`, where:
  ///  - `lyrics`                -> plain lyrics,
  ///  - `synced_lyrics`         -> Telugu (main),
  ///  - `synced_lyrics_en`      -> English (Translation),
  ///  - `synced_lyrics_hi`      -> Hindi (Translation),
  ///  - `synced_lyrics_en_tr`   -> English (Transliteration),
  ///  - `synced_lyrics_hi_tr`   -> Hindi (Transliteration).
  /// The lyrics provider prefers these server-provided lyrics and falls back
  /// to LRCLib only when they are absent. The extra language columns are
  /// returned even when null so the client can fill in the blank language
  /// rows without an extra request.
  Future<Response> getLyrics(Request request, String id) async {
    try {
      final sb = await _supabase;
      // Per-track and memory-only: reopening the lyrics screen for a track that
      // was already opened should not cost another round trip. The row is
      // immutable once uploaded, hence the long TTL.
      final raw = await CatalogCache.instance.object(
        'lyrics-$id',
        ttl: _trackFactTtl,
        persist: false,
        fetch: () async {
          final row = await sb
              .from('tracks')
              .select(
                'lyrics,synced_lyrics,synced_lyrics_en,synced_lyrics_hi,'
                'synced_lyrics_en_tr,synced_lyrics_hi_tr,'
                'plain_lyrics,plain_lyrics_en,plain_lyrics_hi,'
                'plain_lyrics_en_tr,plain_lyrics_hi_tr',
              )
              .eq('id', id)
              .maybeSingle();
          return row == null ? null : Map<String, dynamic>.from(row);
        },
      );
      if (raw == null) {
        return Response.notFound('{"error":"Track not found"}');
      }
      return Response.ok(
        jsonEncode({
          'lyrics': raw['lyrics'] as String?,
          'synced_lyrics': raw['synced_lyrics'] as String?,
          'synced_lyrics_en': raw['synced_lyrics_en'] as String?,
          'synced_lyrics_hi': raw['synced_lyrics_hi'] as String?,
          'synced_lyrics_en_tr': raw['synced_lyrics_en_tr'] as String?,
          'synced_lyrics_hi_tr': raw['synced_lyrics_hi_tr'] as String?,
          'plain_lyrics': raw['plain_lyrics'] as String?,
          'plain_lyrics_en': raw['plain_lyrics_en'] as String?,
          'plain_lyrics_hi': raw['plain_lyrics_hi'] as String?,
          'plain_lyrics_en_tr': raw['plain_lyrics_en_tr'] as String?,
          'plain_lyrics_hi_tr': raw['plain_lyrics_hi_tr'] as String?,
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// POST /supabase/plays
  ///
  /// Records a play for a track so "Top Trending" reflects global listening
  /// across all users. Body: `{track_id}`. Uses the SECURITY DEFINER
  /// `record_play` RPC so anonymous clients can record plays without a session.
  Future<Response> recordPlay(Request request) async {
    try {
      final body = await request.readAsString();
      final data = body.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(body) as Map<String, dynamic>;
      final trackId =
          (data['track_id'] ?? data['trackId'] ?? '').toString().trim();
      if (trackId.isEmpty) {
        return Response.badRequest(body: '{"error":"track_id required"}');
      }
      final sb = await _supabase;
      await sb.rpc('record_play', params: {'track_id': trackId});
      return Response.ok('{"status":"ok"}');
    } catch (e) {
      // Never fail playback because of analytics.
      return Response.ok('{"status":"ok","skipped":true}');
    }
  }

  /// GET /supabase/plays/trending
  ///
  /// Returns the global play count for every track: `{counts: {track_id: n}}`.
  Future<Response> getPlayCounts(Request request) async {
    try {
      final counts = await _playCounts();
      return Response.ok(
        jsonEncode({'counts': counts}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.ok(jsonEncode({'counts': <String, int>{}}));
    }
  }

  /// GET /supabase/language-orders
  ///
  /// The admin's saved track sequence for each "<Language> Songs" shelf, as
  /// `{orders: {language: [track_id, ...]}}`, in position order.
  ///
  /// Owner's round-5 item 9. Read through the anon key exactly like
  /// `album_songs` (migration 015), so the app can apply the sequence the admin
  /// saved; writes stay service-role only. A language with no saved order is
  /// absent from the map, and the app keeps the catalogue order it already shows -
  /// so this is a no-op until the admin sequences something, and a no-op if
  /// migration 065 has not been run (the read throws and is swallowed).
  Future<Response> getLanguageOrders(Request request) async {
    try {
      final rows = await CatalogCache.instance.rows(
        'language-song-order',
        ttl: _catalogueTtl,
        fetch: () async {
          final sb = await _supabase;
          final raw = await sb
              .from('language_song_order')
              .select('language, track_id, position')
              .order('position', ascending: true);
          final maps = <Map<String, dynamic>>[];
          for (final row in raw as List<dynamic>) {
            final m = (row as Map).cast<String, dynamic>();
            final language = m['language']?.toString().trim() ?? '';
            final trackId = m['track_id']?.toString().trim() ?? '';
            if (language.isEmpty || trackId.isEmpty) continue;
            maps.add(m);
          }
          return maps;
        },
      );

      final orders = <String, List<String>>{};
      for (final row in rows) {
        final language = row['language']?.toString().trim() ?? '';
        final trackId = row['track_id']?.toString().trim() ?? '';
        if (language.isEmpty || trackId.isEmpty) continue;
        (orders[language] ??= <String>[]).add(trackId);
      }
      return Response.ok(
        jsonEncode({'orders': orders}),
        headers: {'content-type': 'application/json'},
      );
    } catch (_) {
      return Response.ok(jsonEncode({'orders': <String, List<String>>{}}));
    }
  }

  /// GET /supabase/search
  ///
  /// Search the tracks catalog. Behaviour:
  ///  - `q` non-empty: filter by title / artist (`ilike`).
  ///  - `q` empty: return the full catalog (so an empty search lists all
  ///    songs instead of showing nothing).
  ///  - `limit` (default 100, max 500) controls the page size.
  ///  - `tracks=true` / `all=true` select the response shape (list vs object).
  Future<Response> search(Request request) async {
    try {
      final uri = request.requestedUri;
      final q = (uri.queryParameters['q'] ?? '').trim();
      final allMode = uri.queryParameters['all'] == 'true';
      final tracksMode = uri.queryParameters['tracks'] == 'true';
      final limit = (int.tryParse(uri.queryParameters['limit'] ?? '') ?? 100)
          .clamp(1, 500);

      // Cached per (query, limit), memory-only: a search the reader repeats - or
      // retypes while the results are still on screen - is answered instantly,
      // while the set of distinct queries cannot grow a persistent store without
      // bound. The projection matches the catalogue's, for the same reason:
      // nothing below reads the synced_lyrics* columns.
      final data = await CatalogCache.instance.rows(
        'search-${q.isEmpty ? '__empty__' : q}-$limit',
        ttl: _catalogueTtl,
        persist: false,
        fetch: () async {
          final sb = await _supabase;
          final PostgrestList raw;
          if (q.isNotEmpty) {
            final pattern = '%$q%';
            raw = await sb
                .from('tracks')
                .select(_trackListColumns)
                .or('title.ilike.$pattern,artist_names_text.ilike.$pattern')
                .order('featured_order', ascending: true, nullsFirst: false)
                .order('created_at', ascending: true)
                .limit(limit);
          } else {
            raw = await sb
                .from('tracks')
                .select(_trackListColumns)
                .order('featured_order', ascending: true, nullsFirst: false)
                .order('created_at', ascending: true)
                .limit(limit);
          }
          return raw.cast<Map<String, dynamic>>();
        },
      );

      final matchItems = data
          .map((t) => {
                'id': t['id'],
                'title': t['title'],
                'artists': t['artist_names'],
                'duration': (t['duration'] ?? 0) * 1000000,
                'thumbnail': t['thumbnail'],
                'status': t['status'] ?? 'free',
                'externalUri': '',
              })
          .toList();

      final fullTracks = data.map(_trackToJson).toList();

      if (allMode) {
        return Response.ok(
          jsonEncode({
            'tracks': fullTracks,
            'albums': [],
            'artists': [],
            // No prebuilt/owner playlists: search results never include them.
            'playlists': [],
          }),
          headers: {'content-type': 'application/json'},
        );
      }
      if (tracksMode) {
        // Return a plain JSON array: the Supabase plugin's `tracks()` wraps the
        // response body directly as `items: response.data`, so the body must be
        // the list itself (not an `{items: [...]}` envelope).
        return Response.ok(
          jsonEncode(fullTracks),
          headers: {'content-type': 'application/json'},
        );
      }
      return Response.ok(jsonEncode(matchItems),
          headers: {'content-type': 'application/json'});
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/stream/<id>
  Future<Response> getStreamUrl(Request request, String id) async {
    try {
      final sb = await _supabase;
      final raw = await CatalogCache.instance.object(
        'stream-source-$id',
        ttl: _trackFactTtl,
        persist: false,
        fetch: () async {
          final row = await sb
              .from('tracks')
              .select('storage_path,status')
              .eq('id', id)
              .single();
          return Map<String, dynamic>.from(row);
        },
      );
      if (raw == null) {
        // The row is cached only after a successful `.single()`, so a null here
        // means the entry was cleared and the refetch found nothing. Same status
        // the previous `.single()` failure produced, with a concrete message.
        return Response.internalServerError(
            body: '{"error":"Track not found"}');
      }
      // Listening requires a signed-in user for EVERY track, free or paid, so no
      // stream URL is handed out without a session â€” same rule the /stream/<id>
      // proxy enforces (see playback.dart). Refusing here closes the second way
      // to obtain playable audio from the local server.
      if (!PremiumAccess.isPlaybackAllowed(ref)) {
        return Response(
          401,
          body: '{"error":"Sign in required to listen"}',
          headers: {'content-type': 'application/json'},
        );
      }
      // Paid tracks are locked for free users â€” refuse to hand out a stream
      // URL even if a client bypasses the UI.
      if (raw['status'] == 'paid' && !PremiumAccess.isPremiumUser(ref)) {
        return Response.forbidden(
            '{"error":"This track requires a premium subscription"}');
      }
      final storagePath = raw['storage_path'] as String;
      final ext = storagePath.split('.').last.toLowerCase();
      final fmt = ext == 'm4a'
          ? 'mp4'
          : ext == 'weba'
              ? 'webm'
              : ext;

      // Stream from the Cloudflare R2 public CDN only. There is deliberately no
      // Supabase Storage fallback here: signed-URL audio exhausted the Storage
      // CDN (cached) egress quota, so an unconfigured CDN is reported as an
      // explicit error rather than silently falling back.
      final url = r2StreamUrl(storagePath);
      if (url == null) {
        return Response.internalServerError(
          body: '{"error":"Audio CDN is not configured (R2_BASE_URL missing)"}',
        );
      }
      return Response.ok(
        jsonEncode({
          'url': url,
          'container': fmt,
          'type': 'lossy',
          'codec': fmt == 'opus'
              ? 'opus'
              : fmt == 'mp3'
                  ? 'mp3'
                  : fmt,
          'bitrate': fmt == 'opus' ? 96000 : 128000,
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/browse/sections
  Future<Response> getBrowseSections(Request request) async {
    try {
      final tracks = await _fetchAllTracks(limit: 500);
      final sections = tracks.map((t) {
        final rawArtists = t['artist_names'] as List<dynamic>?;
        final artists = rawArtists
                ?.map((name) => {
                      'id': name
                          .toString()
                          .toLowerCase()
                          .replaceAll(RegExp(r'\s+'), '-'),
                      'name': name,
                      'externalUri': '',
                      'images': null,
                    })
                .toList() ??
            [];
        return {
          'id': 'section-${t['id']}',
          'title': t['title'],
          'externalUri': '',
          'browseMore': false,
          'items': [
            {
              'id': 'album-${t['id']}',
              'name': t['title'],
              'externalUri': '',
              'artists': artists,
              'images': t['thumbnail'] != null
                  ? [
                      {'url': t['thumbnail'], 'width': 300, 'height': 300}
                    ]
                  : [],
              'albumType': 'single',
              'releaseDate': null,
            }
          ],
        };
      }).toList();
      return Response.ok(
        jsonEncode({
          'items': sections,
          'limit': 100,
          'nextOffset': null,
          'total': sections.length,
          'hasMore': false,
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/browse/sections/<id>/items
  Future<Response> getBrowseSectionItems(Request request, String id) async {
    try {
      final tracks = await _fetchAllTracks(limit: 500);
      final items = [
        {
          'id': 'supabase-all-tracks',
          'name': 'All Songs',
          'description': '${tracks.length} tracks',
          'externalUri': '',
          'owner': _defaultUser,
          'images': tracks.isNotEmpty && tracks.first['thumbnail'] != null
              ? [
                  {
                    'url': tracks.first['thumbnail'],
                    'width': 300,
                    'height': 300
                  }
                ]
              : [],
        }
      ];
      return Response.ok(
        jsonEncode({
          'items': items,
          'limit': 50,
          'nextOffset': null,
          'total': items.length,
          'hasMore': false
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/tracks/<id>
  Future<Response> getTrack(Request request, String id) async {
    try {
      final sb = await _supabase;
      final raw = await CatalogCache.instance.object(
        'track-$id',
        ttl: _trackFactTtl,
        persist: false,
        fetch: () async {
          final row = await sb.from('tracks').select().eq('id', id).single();
          return Map<String, dynamic>.from(row);
        },
      );
      return Response.ok(
        jsonEncode(_trackToJson(raw!)),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/playlists/<id>
  ///
  /// Returns a single playlist. Supports:
  ///  - owner playlists: `supabase-all-tracks` (the whole catalog) and
  ///    per-artist playlists `artist-<slug>` ("<Artist> â€” all songs").
  ///  - local user playlists: `local-<id>` (stored in the on-device drift DB).
  Future<Response> getPlaylist(Request request, String id) async {
    try {
      final tracks = await _fetchAllTracks(limit: 500);
      if (id.startsWith('local-')) {
        final db = ref.read(databaseProvider);
        final row = await (db.select(db.localPlaylistsTable)
              ..where((t) => t.id.equals(id.substring('local-'.length))))
            .getSingleOrNull();
        if (row == null) return Response.notFound('{"error":"Not found"}');
        final songRows = await (db.select(db.localPlaylistSongsTable)
              ..where((t) => t.playlistId.equals(row.id)))
            .get();
        final songTracks = tracks
            .where((t) => songRows.any((s) => s.trackId == t['id'].toString()))
            .toList();
        final playCounts = await _playCounts();
        return Response.ok(
          jsonEncode({
            'id': id,
            'name': row.name,
            'description': row.description,
            'externalUri': '',
            'owner': _defaultUser,
            'images': _coverImagesFor(songTracks, playCounts),
            'totalTracks': songRows.length,
          }),
          headers: {'content-type': 'application/json'},
        );
      }

      final isArtistPlaylist = id.startsWith('artist-');
      final rawArtistName = isArtistPlaylist
          ? id.substring('artist-'.length).replaceAll('-', ' ')
          : null;
      final artistName = rawArtistName?.toLowerCase();
      if (rawArtistName != null &&
          rawArtistName.toLowerCase() == _hiddenArtistName.toLowerCase()) {
        return Response.notFound('{"error":"Not found"}');
      }
      final isMonthPlaylist = id.startsWith('month-');
      final monthKey = isMonthPlaylist ? id.substring('month-'.length) : null;

      List<Map<String, dynamic>> filtered;
      if (monthKey != null) {
        filtered = tracks.where((t) {
          final created = t['created_at']?.toString();
          return created != null && monthsKey(created) == monthKey;
        }).toList();
        final name = _monthPlaylistName(monthKey);
        final playCounts = await _playCounts();
        return Response.ok(
          jsonEncode({
            'id': id,
            'name': name,
            'description': '${filtered.length} tracks',
            'externalUri': '',
            'owner': _defaultUser,
            'images': _coverImagesFor(filtered, playCounts),
            'totalTracks': filtered.length,
          }),
          headers: {'content-type': 'application/json'},
        );
      } else {
        filtered = artistName == null
            ? tracks
            : tracks.where((t) {
                final names = (t['artist_names'] as List<dynamic>?)
                        ?.map((e) => e.toString().toLowerCase())
                        .toList() ??
                    const [];
                return names.any((n) => n.contains(artistName));
              }).toList();
      }

      final name = id == 'supabase-all-tracks'
          ? 'All Songs'
          : (rawArtistName ?? 'All Songs');
      final playCounts = await _playCounts();
      return Response.ok(
        jsonEncode({
          'id': id,
          'name': name,
          'description': '${filtered.length} tracks',
          'externalUri': '',
          'owner': _defaultUser,
          'images': _coverImagesFor(filtered, playCounts),
          'totalTracks': filtered.length,
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/playlists/<id>/tracks
  Future<Response> getPlaylistTracks(Request request, String id) async {
    try {
      final tracks = await _fetchAllTracks(limit: 500);

      if (id.startsWith('local-')) {
        final db = ref.read(databaseProvider);
        final row = await (db.select(db.localPlaylistsTable)
              ..where((t) => t.id.equals(id.substring('local-'.length))))
            .getSingleOrNull();
        if (row == null) return Response.notFound('{"error":"Not found"}');
        final songRows = await (db.select(db.localPlaylistSongsTable)
              ..where((t) => t.playlistId.equals(row.id))
              ..orderBy([(t) => OrderingTerm.asc(t.position)]))
            .get();
        final items = <Map<String, dynamic>>[];
        for (final song in songRows) {
          final track = tracks
              .where((t) => t['id'].toString() == song.trackId)
              .firstOrNull;
          if (track != null) items.add(_trackToJson(track));
        }
        return Response.ok(
          jsonEncode({
            'items': items,
            'limit': 500,
            'nextOffset': null,
            'total': items.length,
            'hasMore': false
          }),
          headers: {'content-type': 'application/json'},
        );
      }

      final isArtistPlaylist = id.startsWith('artist-');
      final rawArtistName = isArtistPlaylist
          ? id.substring('artist-'.length).replaceAll('-', ' ')
          : null;
      final artistName = rawArtistName?.toLowerCase();
      if (rawArtistName != null &&
          rawArtistName.toLowerCase() == _hiddenArtistName.toLowerCase()) {
        return Response.notFound('{"error":"Not found"}');
      }
      final isMonthPlaylist = id.startsWith('month-');
      final monthKey = isMonthPlaylist ? id.substring('month-'.length) : null;

      final filtered = monthKey != null
          ? tracks.where((t) {
              final created = t['created_at']?.toString();
              return created != null && monthsKey(created) == monthKey;
            }).toList()
          : (artistName == null
              ? tracks
              : tracks.where((t) {
                  final names = (t['artist_names'] as List<dynamic>?)
                          ?.map((e) => e.toString().toLowerCase())
                          .toList() ??
                      const [];
                  return names.any((n) => n.contains(artistName));
                }).toList());
      final items = filtered.map(_trackToJson).toList();
      return Response.ok(
        jsonEncode({
          'items': items,
          'limit': 500,
          'nextOffset': null,
          'total': items.length,
          'hasMore': false
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/albums/<id>
  ///
  /// Returns a single album grouped by album name (or by language for the
  /// auto-generated "All <Language> Songs" albums), with the cover taken from
  /// its most played track. `id` is the album slug (e.g.
  /// `album-madhava-manohara` or `album-language-telugu`).
  Future<Response> getAlbum(Request request, String id) async {
    try {
      final tracks = await _fetchAllTracks(limit: 500);

      // Language albums: id `album-language-<lang>` -> all tracks of that lang.
      if (id.startsWith('album-language-')) {
        final lang =
            id.substring('album-language-'.length).replaceAll('-', ' ').trim();
        final langTracks = tracks
            .where((t) =>
                (t['language']?.toString().trim() ?? '').toLowerCase() ==
                lang.toLowerCase())
            .toList();
        if (langTracks.isEmpty) {
          return Response.notFound('{"error":"Album not found"}');
        }
        final first = langTracks.first;
        final rawArtists = first['artist_names'] as List<dynamic>?;
        final artists = rawArtists
                ?.map((name) => {
                      'id': name
                          .toString()
                          .toLowerCase()
                          .replaceAll(RegExp(r'\s+'), '-'),
                      'name': name,
                      'externalUri': '',
                      'images': null,
                    })
                .toList() ??
            [];
        final playCounts = await _playCounts();
        return Response.ok(
          jsonEncode({
            'id': id,
            'name': 'All ${first['language']} Songs',
            'artists': artists,
            'images': _coverImagesFor(langTracks, playCounts),
            'releaseDate': null,
            'externalUri': '',
            'totalTracks': langTracks.length,
            'albumType': 'album',
            'recordLabel': null,
            'genres': [],
          }),
          headers: {'content-type': 'application/json'},
        );
      }

      final albumTracks = tracks.where((t) {
        final name = t['album']?.toString().trim();
        final albumName = name != null && name.isNotEmpty
            ? name
            : (t['title']?.toString() ?? '');
        return albumName.isNotEmpty && _albumId(albumName) == id;
      }).toList();
      if (albumTracks.isEmpty) {
        return Response.notFound('{"error":"Album not found"}');
      }
      final first = albumTracks.first;
      final rawArtists = first['artist_names'] as List<dynamic>?;
      final artists = rawArtists
              ?.map((name) => {
                    'id': name
                        .toString()
                        .toLowerCase()
                        .replaceAll(RegExp(r'\s+'), '-'),
                    'name': name,
                    'externalUri': '',
                    'images': null,
                  })
              .toList() ??
          [];
      final playCounts = await _playCounts();
      return Response.ok(
        jsonEncode({
          'id': id,
          'name': first['album']?.toString().trim().isNotEmpty == true
              ? first['album']
              : first['title'],
          'artists': artists,
          'images': _coverImagesFor(albumTracks, playCounts),
          'releaseDate': null,
          'externalUri': '',
          'totalTracks': albumTracks.length,
          'albumType': 'album',
          'recordLabel': null,
          'genres': [],
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/albums/<id>/tracks
  ///
  /// Returns the tracks that belong to the given album (grouped by album name,
  /// or by language for the auto-generated "All <Language> Songs" albums).
  Future<Response> getAlbumTracks(Request request, String id) async {
    try {
      final tracks = await _fetchAllTracks(limit: 500);

      // Admin-created album (public.albums uuid): return the tracks explicitly
      // assigned to it via tracks.album_id.
      if (!id.startsWith('album-')) {
        final adminItems = tracks
            .where((t) => t['album_id']?.toString() == id)
            .map(_trackToJson)
            .toList();
        return Response.ok(
          jsonEncode({
            'items': adminItems,
            'limit': 500,
            'nextOffset': null,
            'total': adminItems.length,
            'hasMore': false
          }),
          headers: {'content-type': 'application/json'},
        );
      }

      // Language albums: id `album-language-<lang>` -> all tracks of that lang.
      if (id.startsWith('album-language-')) {
        final lang =
            id.substring('album-language-'.length).replaceAll('-', ' ').trim();
        final items = tracks
            .where((t) =>
                (t['language']?.toString().trim() ?? '').toLowerCase() ==
                lang.toLowerCase())
            .map(_trackToJson)
            .toList();
        return Response.ok(
          jsonEncode({
            'items': items,
            'limit': 500,
            'nextOffset': null,
            'total': items.length,
            'hasMore': false
          }),
          headers: {'content-type': 'application/json'},
        );
      }

      final items = tracks
          .where((t) {
            final name = t['album']?.toString().trim();
            final albumName = name != null && name.isNotEmpty
                ? name
                : (t['title']?.toString() ?? '');
            return albumName.isNotEmpty && _albumId(albumName) == id;
          })
          .map(_trackToJson)
          .toList();
      return Response.ok(
        jsonEncode({
          'items': items,
          'limit': 500,
          'nextOffset': null,
          'total': items.length,
          'hasMore': false
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/albums
  ///
  /// Returns the catalog grouped into albums (by album name). Each album's
  /// cover is the thumbnail of its most played track, so the home "Albums"
  /// section shows the art users actually listen to. Sorted by play count
  /// (most played first), then name.
  Future<Response> getAlbums(Request request) async {
    try {
      final tracks = await _fetchAllTracks(limit: 500);
      final playCounts = await _playCounts();

      final byAlbum = <String, List<Map<String, dynamic>>>{};
      for (final t in tracks) {
        final name = t['album']?.toString().trim().isNotEmpty == true
            ? t['album'].toString().trim()
            : t['title'].toString();
        byAlbum.putIfAbsent(name, () => []).add(t);
      }

      final albums = byAlbum.entries.map((entry) {
        final albumTracks = entry.value;
        final first = albumTracks.first;
        final rawArtists = first['artist_names'] as List<dynamic>?;
        final artists = rawArtists
                ?.map((name) => {
                      'id': name
                          .toString()
                          .toLowerCase()
                          .replaceAll(RegExp(r'\s+'), '-'),
                      'name': name,
                      'externalUri': '',
                      'images': null,
                    })
                .toList() ??
            [];
        final totalPlays = albumTracks.fold<int>(
          0,
          (sum, t) => sum + (playCounts[t['id']?.toString()] ?? 0),
        );
        return {
          'id': _albumId(entry.key),
          'name': entry.key,
          'externalUri': '',
          'artists': artists,
          'images': _coverImagesFor(albumTracks, playCounts),
          'albumType': 'album',
          'releaseDate': null,
          'totalTracks': albumTracks.length,
          'totalPlays': totalPlays,
        };
      }).toList();

      // Language albums: "All Telugu Songs", "All Kannada Songs", ... Each
      // groups every track tagged with that language (untagged tracks are
      // skipped). Cover is the most played track of that language.
      final byLanguage = <String, List<Map<String, dynamic>>>{};
      for (final t in tracks) {
        final lang = t['language']?.toString().trim();
        if (lang == null || lang.isEmpty) continue;
        byLanguage.putIfAbsent(lang, () => []).add(t);
      }
      for (final entry in byLanguage.entries) {
        final langTracks = entry.value;
        final first = langTracks.first;
        final rawArtists = first['artist_names'] as List<dynamic>?;
        final artists = rawArtists
                ?.map((name) => {
                      'id': name
                          .toString()
                          .toLowerCase()
                          .replaceAll(RegExp(r'\s+'), '-'),
                      'name': name,
                      'externalUri': '',
                      'images': null,
                    })
                .toList() ??
            [];
        final totalPlays = langTracks.fold<int>(
          0,
          (sum, t) => sum + (playCounts[t['id']?.toString()] ?? 0),
        );
        final langKey = entry.key.toLowerCase().replaceAll(RegExp(r'\s+'), '-');
        albums.add({
          'id': 'album-language-$langKey',
          'name': 'All ${entry.key} Songs',
          'externalUri': '',
          'artists': artists,
          'images': _coverImagesFor(langTracks, playCounts),
          'albumType': 'album',
          'releaseDate': null,
          'totalTracks': langTracks.length,
          'totalPlays': totalPlays,
        });
      }

      albums.sort((a, b) {
        final cmp = (b['totalPlays'] as int).compareTo(a['totalPlays'] as int);
        if (cmp != 0) return cmp;
        return a['name'].toString().compareTo(b['name'].toString());
      });

      return Response.ok(
        jsonEncode({
          'items': albums,
          'limit': 500,
          'nextOffset': null,
          'total': albums.length,
          'hasMore': false,
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/artists/<id>
  Future<Response> getArtist(Request request, String id) async {
    try {
      final tracks = await _fetchAllTracks(limit: 500);
      final name = id.replaceAll('-', ' ');
      final matched = tracks.where((t) {
        final names = (t['artist_names'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList() ??
            const <String>[];
        return names.contains(name) ||
            names.any((n) => n.toLowerCase().contains(name.toLowerCase()));
      }).toList();
      final first = matched.isNotEmpty ? matched.first : null;
      return Response.ok(
        jsonEncode({
          'id': id,
          'name': first?['artist_names'] is List &&
                  (first!['artist_names'] as List).isNotEmpty
              ? (first['artist_names'] as List).first.toString()
              : name,
          'externalUri': '',
          'images': first?['thumbnail'] != null
              ? [
                  {'url': first!['thumbnail'], 'width': 300, 'height': 300}
                ]
              : [],
          'genres': null,
          'followers': null,
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/artists/<id>/top-tracks
  Future<Response> getArtistTopTracks(Request request, String id) async {
    try {
      final tracks = await _fetchAllTracks(limit: 500);
      final name = id.replaceAll('-', ' ');
      final matched = tracks.where((t) {
        final names = (t['artist_names'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList() ??
            const <String>[];
        return names.contains(name) ||
            names.any((n) => n.toLowerCase().contains(name.toLowerCase()));
      }).toList();
      final items = matched.map(_trackToJson).toList();
      return Response.ok(
        jsonEncode({
          'items': items,
          'limit': 500,
          'nextOffset': null,
          'total': items.length,
          'hasMore': false
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/users/me
  Future<Response> getUserMe(Request request) async {
    return Response.ok(jsonEncode(_defaultUser),
        headers: {'content-type': 'application/json'});
  }

  /// GET /supabase/liked-songs/supabase
  ///
  /// Returns the tracks the user liked on this device (stored in the local
  /// drift DB). The app works without a Supabase account, so likes are kept
  /// on-device and served through the local stream server.
  Future<Response> getLikedSongs(Request request) async {
    try {
      final db = ref.read(databaseProvider);
      final rows = await (db.select(db.localLikedSongsTable)
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
          .get();
      if (rows.isEmpty) {
        return Response.ok(jsonEncode(const []),
            headers: {'content-type': 'application/json'});
      }
      final tracks = await _fetchAllTracks(limit: 500);
      final items = <Map<String, dynamic>>[];
      for (final row in rows) {
        final track =
            tracks.where((t) => t['id'].toString() == row.trackId).firstOrNull;
        if (track != null) items.add(_trackToJson(track));
      }
      return Response.ok(
        jsonEncode(items),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// POST /supabase/liked-songs
  ///
  /// Records a liked track locally. Body: `{track_id}`.
  Future<Response> addLikedSong(Request request) async {
    try {
      final body = await request.readAsString();
      final data = body.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(body) as Map<String, dynamic>;
      final trackId =
          (data['track_id'] ?? data['trackId'] ?? '').toString().trim();
      if (trackId.isEmpty) {
        return Response.badRequest(body: '{"error":"track_id required"}');
      }
      final db = ref.read(databaseProvider);
      final existing = await (db.select(db.localLikedSongsTable)
            ..where((t) => t.trackId.equals(trackId)))
          .getSingleOrNull();
      if (existing == null) {
        await db.into(db.localLikedSongsTable).insert(
              LocalLikedSongsTableCompanion.insert(trackId: trackId),
            );
      }
      return Response.ok(
        jsonEncode({'success': true}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// POST /supabase/liked-songs/bulk
  ///
  /// Restores many liked tracks in ONE local write. Body: `{track_ids: [...]}`.
  ///
  /// Owner's round-5 item 18: the account's likes can now be read back, but merging
  /// them one POST at a time would be a round trip per like (up to 2000). This
  /// inserts the whole set in a single drift batch, and is idempotent - ids already
  /// liked locally are skipped - so running it on every sign-in cannot duplicate rows.
  ///
  /// LOCAL WRITE ONLY, deliberately: these ids came FROM the account, so echoing each
  /// one back would be a pointless write amplification (and would fight the consent
  /// gate). The caller must not call this while merely restoring.
  Future<Response> addLikedSongsBulk(Request request) async {
    try {
      final body = await request.readAsString();
      final data = body.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(body) as Map<String, dynamic>;
      final raw = data['track_ids'] ?? data['trackIds'];
      if (raw is! List) {
        return Response.badRequest(body: '{"error":"track_ids array required"}');
      }

      final ids = <String>[];
      final seen = <String>{};
      for (final value in raw) {
        final id = value?.toString().trim() ?? '';
        if (id.isEmpty || !seen.add(id)) continue;
        ids.add(id);
        if (ids.length >= 2000) break;
      }
      const jsonHeaders = {'content-type': 'application/json'};
      if (ids.isEmpty) {
        return Response.ok(jsonEncode({'inserted': 0}), headers: jsonHeaders);
      }

      final db = ref.read(databaseProvider);
      final existingRows = await (db.select(db.localLikedSongsTable)
            ..where((t) => t.trackId.isIn(ids)))
          .get();
      final existing = existingRows.map((r) => r.trackId).toSet();
      final toInsert = ids.where((id) => !existing.contains(id)).toList();

      if (toInsert.isNotEmpty) {
        await db.batch((batch) {
          for (final id in toInsert) {
            batch.insert(
              db.localLikedSongsTable,
              LocalLikedSongsTableCompanion.insert(trackId: id),
              // insertOrIgnore: the pre-check above already filtered them, but a
              // concurrent single like must not make the whole batch fail.
              mode: InsertMode.insertOrIgnore,
            );
          }
        });
      }

      return Response.ok(
        jsonEncode({'inserted': toInsert.length}),
        headers: jsonHeaders,
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// DELETE /supabase/liked-songs/<trackId>
  Future<Response> removeLikedSong(Request request, String trackId) async {
    try {
      final db = ref.read(databaseProvider);
      await (db.delete(db.localLikedSongsTable)
            ..where((t) => t.trackId.equals(trackId)))
          .go();
      return Response.ok(
        jsonEncode({'success': true}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/user-playlists
  ///
  /// Returns the playlists created by the user on this device (stored in the
  /// local drift DB). Each playlist's cover is the most played song inside it.
  Future<Response> getUserPlaylists(Request request) async {
    try {
      final db = ref.read(databaseProvider);
      final rows = await db.select(db.localPlaylistsTable).get();
      final tracks = await _fetchAllTracks(limit: 500);
      final playCounts = await _playCounts();
      final items = <Map<String, dynamic>>[];
      for (final row in rows) {
        final songs = await (db.select(db.localPlaylistSongsTable)
              ..where((t) => t.playlistId.equals(row.id)))
            .get();
        final songTracks = tracks
            .where((t) => songs.any((s) => s.trackId == t['id'].toString()))
            .toList();
        items.add({
          'id': 'local-${row.id}',
          'name': row.name,
          'description': '${songs.length} songs',
          'externalUri': '',
          'owner': _defaultUser,
          'images': _coverImagesFor(songTracks, playCounts),
          'totalTracks': songs.length,
        });
      }
      return Response.ok(
        jsonEncode({
          'items': items,
          'limit': 500,
          'nextOffset': null,
          'total': items.length,
          'hasMore': false
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/user-playlists/export
  ///
  /// The same device playlists as [getUserPlaylists], but in the shape the
  /// consented listening-data upload needs: `{playlists: [{name, trackIds}]}`.
  ///
  /// It exists as a SEPARATE route rather than an extra field on
  /// [getUserPlaylists] because the UI shape is already consumed by the library
  /// and search screens: adding a field would be harmless, but a dedicated route
  /// means the upload can never be affected by a change to what those screens
  /// render, and the exported document is exactly the server's
  /// `user_replace_playlists(playlists jsonb)` contract.
  ///
  /// Reads only the local drift tables. Never throws to the caller: a database
  /// error answers 500, which the sync treats as "try again later".
  Future<Response> exportUserPlaylists(Request request) async {
    try {
      final db = ref.read(databaseProvider);
      final rows = await db.select(db.localPlaylistsTable).get();
      final playlists = <Map<String, dynamic>>[];
      for (final row in rows) {
        final songs = await (db.select(db.localPlaylistSongsTable)
              ..where((t) => t.playlistId.equals(row.id))
              ..orderBy([(t) => OrderingTerm.asc(t.position)]))
            .get();
        playlists.add({
          'name': row.name,
          'trackIds': [for (final song in songs) song.trackId],
        });
      }
      return Response.ok(
        jsonEncode({'playlists': playlists}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/admin-albums
  ///
  /// Returns the admin-created albums (name + cover) with their assigned
  /// tracks, so the home "Albums" component can show them and clicking one
  /// plays its tracks first-to-last.
  Future<Response> getAdminAlbums(Request request) async {
    try {
      final sb = await _supabase;
      final albums = await CatalogCache.instance.rows(
        'admin-albums',
        ttl: _catalogueTtl,
        fetch: () async {
          final raw = await sb
              .from('albums')
              .select('*')
              .order('featured_order', ascending: true, nullsFirst: false)
              .order('created_at', ascending: true);
          return (raw as List<dynamic>).cast<Map<String, dynamic>>();
        },
      );
      // The same projection the catalogue uses: this fetch is a second copy of
      // the whole tracks table (it is what made this endpoint the slowest on
      // the home screen), and `_trackToJson` reads none of the dropped columns.
      final allTracks = await CatalogCache.instance.rows(
        'admin-albums-tracks',
        ttl: _catalogueTtl,
        fetch: () async {
          final raw = await sb
              .from('tracks')
              .select(_trackListColumns)
              .order('featured_order', ascending: true, nullsFirst: false)
              .order('created_at', ascending: true);
          return (raw as List<dynamic>).cast<Map<String, dynamic>>();
        },
      );

      final byAlbum = <String, List<Map<String, dynamic>>>{};

      // Prefer the many-to-many album_songs membership (multi-album). The
      // app reflects exactly what the admin assigns, so a song appears in
      // every album it belongs to.
      var memberships = <Map<String, dynamic>>[];
      try {
        memberships = await CatalogCache.instance.rows(
          'admin-album-memberships',
          ttl: _catalogueTtl,
          fetch: () async {
            final raw = await sb
                .from('album_songs')
                .select('album_id, track_id, position')
                .order('position', ascending: true);
            return (raw as List<dynamic>).cast<Map<String, dynamic>>();
          },
        );
      } catch (_) {
        // migration 015 not applied â€” fall back to the legacy album_id column.
        // Deliberately not cached: the next attempt should try again, exactly
        // as it did before this cache existed.
      }

      final trackById = <String, Map<String, dynamic>>{
        for (final t in allTracks) t['id'].toString(): t,
      };
      if (memberships.isNotEmpty) {
        final inAlbum = <String, Set<String>>{};
        for (final m in memberships) {
          final albumId = m['album_id']?.toString();
          final trackId = m['track_id']?.toString();
          if (albumId == null || trackId == null) continue;
          final t = trackById[trackId];
          if (t == null) continue;
          (byAlbum[albumId] = byAlbum[albumId] ?? []).add(_trackToJson(t));
          (inAlbum[albumId] = inAlbum[albumId] ?? {}).add(trackId);
        }
        // Safety net: include legacy album_id tracks not yet in membership.
        for (final t in allTracks) {
          final albumId = t['album_id']?.toString();
          if (albumId == null || albumId.isEmpty) continue;
          if ((inAlbum[albumId]?.contains(t['id'].toString())) ?? false) {
            continue;
          }
          (byAlbum[albumId] = byAlbum[albumId] ?? []).add(_trackToJson(t));
        }
      } else {
        for (final t in allTracks) {
          final albumId = t['album_id']?.toString();
          if (albumId == null || albumId.isEmpty) continue;
          (byAlbum[albumId] = byAlbum[albumId] ?? []).add(_trackToJson(t));
        }
      }

      final items = albums.map((a) {
        final id = a['id'].toString();
        final cover = a['cover_url']?.toString();
        return {
          'id': id,
          'name': a['name']?.toString() ?? '',
          'externalUri': '',
          'artists': const <dynamic>[],
          'images': cover != null
              ? [
                  {'url': cover, 'width': 300, 'height': 300}
                ]
              : const [],
          'albumType': 'album',
          'releaseDate': null,
          'status': a['status']?.toString() ?? 'free',
          // Admin-configurable card colors for this album (null = default).
          'cardBgColor': a['card_bg_color'],
          'cardTextColor': a['card_text_color'],
          'tracks': byAlbum[id] ?? const [],
        };
      }).toList();

      return Response.ok(
        jsonEncode({'items': items}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// Reads the EXPLICIT, ordered track membership of one home catalogue
  /// (migration 029), keyed by the owning row's id.
  ///
  /// [idColumn] is `special_id` for shelves and `playlist_id` for featured
  /// playlists. A missing table (migration 029 not applied) degrades to an empty
  /// map so the keyword rule alone still drives the catalogue.
  Future<Map<String, List<String>>> _readTrackMembership(
    SupabaseClient sb,
    String table,
    String idColumn,
  ) async {
    final out = <String, List<String>>{};
    try {
      // Rows are cached rather than the built map: the rows are plain JSON, and
      // rebuilding this map from them costs nothing next to a round trip.
      final rows = await CatalogCache.instance.rows(
        'track-membership-$table',
        ttl: _catalogueTtl,
        fetch: () async {
          final raw = await sb
              .from(table)
              .select('$idColumn, track_id, position')
              .order('position', ascending: true);
          return (raw as List<dynamic>).cast<Map<String, dynamic>>();
        },
      );
      for (final row in rows) {
        final owner = row[idColumn]?.toString();
        final trackId = row['track_id']?.toString();
        if (owner == null ||
            owner.isEmpty ||
            trackId == null ||
            trackId.isEmpty) {
          continue;
        }
        (out[owner] ??= <String>[]).add(trackId);
      }
    } catch (_) {
      // Table absent or unreachable: no hand-picked tracks.
    }
    return out;
  }

  /// GET /supabase/specials
  ///
  /// Returns the home "Specials" shelves. The DATABASE is the only source of
  /// truth â€” the app carries no built-in shelf list any more:
  /// `{items: [{id, title, subtitle, bannerUrl, keywords, matchKeywords,
  /// trackIds, sortOrder, isHidden}]}`.
  ///
  /// `trackIds` is the explicit, ordered list the admin picked by hand;
  /// `keywords` is an optional rule the app applies on top when
  /// `matchKeywords` is true. A missing table degrades to an empty list, which
  /// simply means no shelves are configured.
  Future<Response> getSpecials(Request request) async {
    try {
      final sb = await _supabase;
      List<Map<String, dynamic>> rows = const [];
      try {
        rows = await CatalogCache.instance.rows(
          'home-specials',
          ttl: _catalogueTtl,
          fetch: () async {
            final raw = await sb
                .from('specials')
                .select('*')
                .order('sort_order', ascending: true, nullsFirst: false);
            return (raw as List<dynamic>).cast<Map<String, dynamic>>();
          },
        );
      } catch (_) {
        // Table absent or unreachable: no shelves configured.
        rows = const [];
      }

      final membership =
          await _readTrackMembership(sb, 'special_tracks', 'special_id');

      String? trimmed(dynamic v) {
        final s = v?.toString().trim();
        return (s == null || s.isEmpty) ? null : s;
      }

      final items = rows
          .map((r) => {
                'id': r['id']?.toString() ?? '',
                'title': trimmed(r['title']),
                'subtitle': trimmed(r['subtitle']),
                'bannerUrl': trimmed(r['banner_url']),
                'keywords': trimmed(r['keywords']) ?? '',
                // Absent column (pre-029 row) is treated as "match", which is
                // how the catalogue behaved before the flag existed.
                'matchKeywords': r['match_keywords'] != false,
                'trackIds':
                    membership[r['id']?.toString() ?? ''] ?? const <String>[],
                'sortOrder': r['sort_order'],
                'isHidden': r['is_hidden'] == true,
              })
          .where((m) => (m['id'] as String).isNotEmpty)
          .toList();

      return Response.ok(
        jsonEncode({'items': items}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/ringtone-sources/<trackId>
  ///
  /// The ringtone paths for ONE track, fetched only when the ringtone sheet opens:
  /// `{clip: <key|null>, source: <key|null>}`.
  ///
  /// Owner's round-5 item 25. `clip` is the short ready-made MP3 (`ringtone_storage_path`);
  /// `source` is the optional FULL-LENGTH MP3 (`ringtone_source_storage_path`, migration
  /// 066) that lets the listener pick any 25-30 s window of the whole song.
  ///
  /// Fetched on demand rather than carried on every track object on purpose: the value
  /// is used by exactly one sheet, and adding a column to the catalogue model would mean
  /// a codegen change for a field nothing else reads.
  ///
  /// Defensive: if migration 066 has not run, the `source` column does not exist and the
  /// query is retried without it, so the sheet simply offers the short clip - exactly the
  /// behaviour before this feature.
  Future<Response> getRingtoneSources(Request request, String trackId) async {
    final id = trackId.trim();
    const jsonHeaders = {'content-type': 'application/json'};
    if (id.isEmpty) {
      return Response.badRequest(body: '{"error":"trackId required"}');
    }
    try {
      final sb = await _supabase;
      String? clip;
      String? source;
      try {
        final row = await sb
            .from('tracks')
            .select('ringtone_storage_path, ringtone_source_storage_path')
            .eq('id', id)
            .maybeSingle();
        if (row != null) {
          clip = (row['ringtone_storage_path']?.toString() ?? '').trim();
          source = (row['ringtone_source_storage_path']?.toString() ?? '').trim();
        }
      } catch (_) {
        // Migration 066 absent (unknown column): retry for the clip alone.
        final row = await sb
            .from('tracks')
            .select('ringtone_storage_path')
            .eq('id', id)
            .maybeSingle();
        clip = (row?['ringtone_storage_path']?.toString() ?? '').trim();
        source = null;
      }
      return Response.ok(
        jsonEncode({
          'clip': (clip == null || clip.isEmpty) ? null : clip,
          'source': (source == null || source.isEmpty) ? null : source,
        }),
        headers: jsonHeaders,
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/social-links
  ///
  /// The admin-managed social icons shown at the bottom of the About screen (owner's
  /// round-5 item 24), as `{links: [{platform, url}, ...]}` in display order.
  ///
  /// Stored in the EXISTING `app_settings` key/value table under one JSON key, which
  /// is why this needs no migration: `app_settings` is already publicly readable and
  /// service-role writable (migration 028), exactly like the home wallpaper. A missing
  /// row, a missing table, or malformed JSON all resolve to an EMPTY LIST, so the
  /// About screen simply shows no icons rather than failing - and "no icons" is the
  /// correct render when the admin has configured none.
  Future<Response> getSocialLinks(Request request) async {
    try {
      final sb = await _supabase;
      final links = <Map<String, String>>[];
      try {
        final raw = await CatalogCache.instance.object(
          'about-social-links',
          ttl: _catalogueTtl,
          fetch: () async {
            final row = await sb
                .from('app_settings')
                .select('value')
                .eq('key', 'about_social_links')
                .maybeSingle();
            return row == null ? null : Map<String, dynamic>.from(row);
          },
        );
        final value = raw?['value']?.toString().trim();
        if (value != null && value.isNotEmpty) {
          final decoded = jsonDecode(value);
          if (decoded is List) {
            for (final item in decoded) {
              if (item is! Map) continue;
              final platform = item['platform']?.toString().trim() ?? '';
              final url = item['url']?.toString().trim() ?? '';
              if (platform.isEmpty || url.isEmpty) continue;
              links.add({'platform': platform, 'url': url});
              if (links.length >= 12) break;
            }
          }
        }
      } catch (_) {
        // Table absent, row absent or malformed JSON: no icons.
      }

      return Response.ok(
        jsonEncode({'links': links}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/newest-order
  ///
  /// The admin's "push these to the end of Newest Arrivals" list, as
  /// `{ids: [...]}` in display order (owner request, 2026-12-09).
  ///
  /// Stored as ONE JSON array under `app_settings['newest_arrivals_pushed_last']` -
  /// the same key/value table the wallpaper and the social icons use - which is why
  /// this feature needed no migration. The array is written by the ADMIN server
  /// (`PUT /api/admin/newest-last`) and read here with the public anon key.
  ///
  /// An absent row, a missing table or a malformed value all resolve to an EMPTY
  /// LIST, which the app renders as plain chronological order - the correct fallback,
  /// never an error.
  Future<Response> getNewestOrder(Request request) async {
    const jsonHeaders = {'content-type': 'application/json'};
    try {
      final sb = await _supabase;
      final ids = <String>[];
      try {
        final raw = await CatalogCache.instance.object(
          'newest-order',
          ttl: _catalogueTtl,
          fetch: () async {
            final row = await sb
                .from('app_settings')
                .select('value')
                .eq('key', 'newest_arrivals_pushed_last')
                .maybeSingle();
            return row == null ? null : Map<String, dynamic>.from(row);
          },
        );
        final value = raw?['value']?.toString().trim();
        if (value != null && value.isNotEmpty) {
          final decoded = jsonDecode(value);
          if (decoded is List) {
            for (final item in decoded) {
              final id = item?.toString().trim() ?? '';
              if (id.isEmpty) continue;
              if (ids.contains(id)) continue;
              ids.add(id);
              if (ids.length >= 200) break;
            }
          }
        }
      } catch (_) {
        // No row / no table / malformed JSON: nothing pushed.
      }

      return Response.ok(jsonEncode({'ids': ids}), headers: jsonHeaders);
    } catch (e) {
      return Response.ok(jsonEncode(const {'ids': <String>[]}), headers: jsonHeaders);
    }
  }

  /// GET /supabase/new-arrivals
  ///
  /// Which items are "new" - published within [NewArrivals.window] (48 hours,
  /// owner's request 2026-12-09) - as
  /// `{trackIds: [...], albumIds: [...], featuredIds: [...], specialIds: [...]}`.
  ///
  /// ## Why the answer is an ID SET rather than a field on each item
  /// The badge is needed on four surfaces (carousel banners, deity chips, album
  /// cards, track cards). `SangeetTrackObject` is a freezed model with no date field,
  /// so putting `createdAt` on every item would mean regenerating `metadata.freezed.dart`
  /// and `metadata.g.dart` for a value only these badges read. One small query per
  /// table, answered once and cached, keeps every model untouched.
  ///
  /// `created_at` is the publication date - the same value the (i) dialog shows as
  /// "Released date" - and the comparison is done by PostgREST (`gte`), not by string
  /// comparison in Dart.
  ///
  /// Every set is empty on any failure, which reads as "nothing is new": the badges
  /// simply do not appear, exactly as they would for an older catalogue.
  Future<Response> getNewArrivals(Request request) async {
    const jsonHeaders = {'content-type': 'application/json'};
    try {
      final sb = await _supabase;

      Future<List<String>> idsCreatedSince(String table, String since) async {
        try {
          final rows = await sb
              .from(table)
              .select('id')
              .gte('created_at', since);
          final out = <String>[];
          for (final row in (rows as List<dynamic>)) {
            final id = (row as Map)['id']?.toString().trim() ?? '';
            if (id.isNotEmpty) {
              out.add(id);
            }
          }
          return out;
        } catch (_) {
          // A table without `created_at`, or a transient read error, means "no
          // badges from this surface" - never a failed home screen.
          return const <String>[];
        }
      }

      final payload = await CatalogCache.instance.object(
        'new-arrivals',
        ttl: _catalogueTtl,
        fetch: () async {
          // Computed once per TTL window, for every surface, in one place.
          final since = DateTime.now()
              .toUtc()
              .subtract(const Duration(hours: 48))
              .toIso8601String();
          return <String, dynamic>{
            'trackIds': await idsCreatedSince('tracks', since),
            'albumIds': await idsCreatedSince('albums', since),
            'featuredIds': await idsCreatedSince('featured_playlists', since),
            'specialIds': await idsCreatedSince('specials', since),
          };
        },
      );

      return Response.ok(
        jsonEncode(payload ?? const <String, dynamic>{}),
        headers: jsonHeaders,
      );
    } catch (e) {
      return Response.ok(
        jsonEncode(const <String, dynamic>{}),
        headers: jsonHeaders,
      );
    }
  }

  /// GET /supabase/home-wallpaper
  ///
  /// Returns the admin-managed home-screen wallpaper as
  /// `{url: string|null}`. Stored in `app_settings` under
  /// `home_wallpaper_url` (migration 028). A missing table, a missing row or an
  /// empty value all resolve to `null`, so the home screen simply renders
  /// without a wallpaper rather than failing.
  Future<Response> getHomeWallpaper(Request request) async {
    try {
      final sb = await _supabase;
      String? url;
      try {
        final raw = await CatalogCache.instance.object(
          'home-wallpaper',
          ttl: _catalogueTtl,
          fetch: () async {
            final row = await sb
                .from('app_settings')
                .select('value')
                .eq('key', 'home_wallpaper_url')
                .maybeSingle();
            return row == null ? null : Map<String, dynamic>.from(row);
          },
        );
        final value = raw?['value']?.toString().trim();
        if (value != null && value.isNotEmpty) url = value;
      } catch (_) {
        // Table absent or unreachable: no wallpaper.
        url = null;
      }

      return Response.ok(
        jsonEncode({'url': url}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/featured-playlists
  ///
  /// Returns the "Featured Playlist" chips shown as round buttons under the home
  /// carousel. The DATABASE is the only source of truth â€” the app carries no
  /// built-in chip list any more:
  /// `{items: [{id, title, keywords, matchKeywords, colorFrom, colorTo, icon,
  /// iconUrl, trackIds, sortOrder, isHidden}]}`.
  ///
  /// `trackIds` is the explicit ordered list the admin picked; `keywords` is an
  /// optional rule applied on top when `matchKeywords` is true. `iconUrl` is an
  /// admin-uploaded image that wins over the `icon` glyph name. A missing table
  /// degrades to an empty list, which simply means no chips are configured.
  Future<Response> getFeaturedPlaylists(Request request) async {
    try {
      final sb = await _supabase;
      List<Map<String, dynamic>> rows = const [];
      try {
        rows = await CatalogCache.instance.rows(
          'home-featured-playlists',
          ttl: _catalogueTtl,
          fetch: () async {
            final raw = await sb
                .from('featured_playlists')
                .select('*')
                .order('sort_order', ascending: true, nullsFirst: false);
            return (raw as List<dynamic>).cast<Map<String, dynamic>>();
          },
        );
      } catch (_) {
        rows = const [];
      }

      final membership = await _readTrackMembership(
        sb,
        'featured_playlist_tracks',
        'playlist_id',
      );

      String? trimmed(dynamic v) {
        final s = v?.toString().trim();
        return (s == null || s.isEmpty) ? null : s;
      }

      final items = rows
          .map((r) => {
                'id': r['id']?.toString() ?? '',
                'title': trimmed(r['title']),
                'keywords': trimmed(r['keywords']) ?? '',
                // Absent column (pre-029 row) is treated as "match", which is
                // how the chips behaved before the flag existed.
                'matchKeywords': r['match_keywords'] != false,
                'colorFrom': trimmed(r['color_from']),
                'colorTo': trimmed(r['color_to']),
                'icon': trimmed(r['icon']),
                'iconUrl': trimmed(r['icon_url']),
                // The deity screen's background banner (migration 030). Absent
                // column (pre-030) trims to null, which the app renders as its
                // placeholder banner rather than an empty band.
                'bannerUrl': trimmed(r['banner_url']),
                'trackIds':
                    membership[r['id']?.toString() ?? ''] ?? const <String>[],
                'sortOrder': r['sort_order'],
                'isHidden': r['is_hidden'] == true,
              })
          .where((m) => (m['id'] as String).isNotEmpty)
          .toList();

      return Response.ok(
        jsonEncode({'items': items}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// POST /supabase/api/playlists
  ///
  /// Creates a user playlist in the local drift DB. Body: `{name, description}`.
  Future<Response> createUserPlaylist(Request request) async {
    try {
      final body = await request.readAsString();
      final data = body.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(body) as Map<String, dynamic>;
      final name = (data['name'] ?? data['title'] ?? '').toString().trim();
      if (name.isEmpty) {
        return Response.badRequest(body: '{"error":"name required"}');
      }
      final id = DateTime.now().microsecondsSinceEpoch.toString();
      final db = ref.read(databaseProvider);
      await db.into(db.localPlaylistsTable).insert(
            LocalPlaylistsTableCompanion.insert(
              id: id,
              name: name,
              description: Value((data['description'] ?? '').toString()),
            ),
          );
      return Response(
        201,
        body: jsonEncode({
          'id': 'local-$id',
          'name': name,
          'description': (data['description'] ?? '').toString(),
          'externalUri': '',
          'owner': _defaultUser,
          'images': const [],
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// POST /supabase/api/playlists/<id>/songs
  ///
  /// Adds a track to a local user playlist. Body: `{track_id}`.
  Future<Response> addUserPlaylistSong(Request request, String id) async {
    try {
      final body = await request.readAsString();
      final data = body.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(body) as Map<String, dynamic>;
      final trackId = (data['track_id'] ?? '').toString();
      if (trackId.isEmpty) {
        return Response.badRequest(body: '{"error":"track_id required"}');
      }
      final playlistId = id.startsWith('local-') ? id.substring(6) : id;
      final db = ref.read(databaseProvider);
      final existing = await (db.select(db.localPlaylistSongsTable)
            ..where((t) =>
                t.playlistId.equals(playlistId) & t.trackId.equals(trackId)))
          .get();
      if (existing.isEmpty) {
        final count = await (db.select(db.localPlaylistSongsTable)
              ..where((t) => t.playlistId.equals(playlistId)))
            .get();
        await db.into(db.localPlaylistSongsTable).insert(
              LocalPlaylistSongsTableCompanion.insert(
                playlistId: playlistId,
                trackId: trackId,
                position: Value(count.length),
              ),
            );
      }
      return Response(201,
          body: '{"success":true}',
          headers: {'content-type': 'application/json'});
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// DELETE /supabase/api/playlists/<id>
  Future<Response> deleteUserPlaylist(Request request, String id) async {
    try {
      final playlistId = id.startsWith('local-') ? id.substring(6) : id;
      final db = ref.read(databaseProvider);
      await (db.delete(db.localPlaylistSongsTable)
            ..where((t) => t.playlistId.equals(playlistId)))
          .go();
      await (db.delete(db.localPlaylistsTable)
            ..where((t) => t.id.equals(playlistId)))
          .go();
      return Response.ok('{"success":true}',
          headers: {'content-type': 'application/json'});
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// DELETE /supabase/api/playlists/<playlistId>/songs/<trackId>
  Future<Response> removeUserPlaylistSong(
      Request request, String playlistId, String trackId) async {
    try {
      final pid = playlistId.startsWith('local-')
          ? playlistId.substring(6)
          : playlistId;
      final db = ref.read(databaseProvider);
      await (db.delete(db.localPlaylistSongsTable)
            ..where(
                (t) => t.playlistId.equals(pid) & t.trackId.equals(trackId)))
          .go();
      return Response.ok('{"success":true}',
          headers: {'content-type': 'application/json'});
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/artists
  ///
  /// Returns every artist in the catalog with the number of songs they have.
  Future<Response> getArtists(Request request) async {
    try {
      final tracks = await _fetchAllTracks(limit: 500);
      final byName = <String, int>{};
      final images = <String, String?>{};
      for (final t in tracks) {
        for (final name in (t['artist_names'] as List<dynamic>? ?? const [])) {
          final n = name.toString();
          byName[n] = (byName[n] ?? 0) + 1;
          images[n] ??= t['thumbnail']?.toString();
        }
      }
      final items = byName.entries.map((e) {
        return {
          'id': e.key.toLowerCase().replaceAll(RegExp(r'\s+'), '-'),
          'name': e.key,
          'externalUri': '',
          'images': images[e.key] != null
              ? [
                  {'url': images[e.key], 'width': 300, 'height': 300}
                ]
              : [],
          'genres': null,
          'followers': null,
          'songCount': e.value,
        };
      }).toList();
      return Response.ok(
        jsonEncode({
          'items': items,
          'limit': 500,
          'nextOffset': null,
          'total': items.length,
          'hasMore': false
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/referrals/<userId>/code
  ///
  /// Creates (on first use) and returns the signed-in user's referral code.
  /// The code is generated server-side by a SECURITY DEFINER RPC and is
  /// un-guessable; the same code is always returned for the same user.
  Future<Response> getReferralCode(Request request, String userId) async {
    try {
      final sb = await _supabase;
      final res = await sb
          .rpc('get_or_create_referral_code', params: {'p_user_id': userId});
      if (res.error != null) {
        return Response.internalServerError(
            body: '{"error":"${res.error!.message}"}');
      }
      return Response.ok(
        jsonEncode({'code': res.data}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// POST /supabase/referrals/attribute
  ///
  /// Records that the (newly signed-in) user opened the app via a referral
  /// code. Body: `{code, referred_user_id}`. The RPC validates the code and
  /// rejects self-referral; a user can be attributed at most once.
  Future<Response> recordReferralAttribution(Request request) async {
    try {
      final body = await request.readAsString();
      final data = body.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(body) as Map<String, dynamic>;
      final code = (data['code'] ?? '').toString().trim();
      final referredUserId =
          (data['referred_user_id'] ?? data['referredUserId'] ?? '')
              .toString()
              .trim();
      if (code.isEmpty || referredUserId.isEmpty) {
        return Response.badRequest(
            body: '{"error":"code and referred_user_id required"}');
      }
      final sb = await _supabase;
      final res = await sb.rpc(
        'record_referral_attribution',
        params: {'p_code': code, 'p_referred_user_id': referredUserId},
      );
      if (res.error != null) {
        return Response.internalServerError(
            body: '{"error":"${res.error!.message}"}');
      }
      return Response.ok(
        jsonEncode({'success': res.data}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// GET /supabase/referrals/<userId>/summary
  ///
  /// Returns the signed-in user's referral earnings summary: their code,
  /// number of referred sign-ups, and pending/credited/total commission.
  Future<Response> getReferralSummary(Request request, String userId) async {
    try {
      final sb = await _supabase;
      final res =
          await sb.rpc('get_referral_summary', params: {'p_user_id': userId});
      if (res.error != null) {
        return Response.internalServerError(
            body: '{"error":"${res.error!.message}"}');
      }
      final rows = (res.data as List<dynamic>? ?? const []);
      final row =
          rows.isNotEmpty ? (rows.first as Map) : const <String, dynamic>{};
      return Response.ok(
        jsonEncode({
          'code': row['code'],
          'referralCount': row['referral_count'] ?? 0,
          'pendingAmount': row['pending_amount'] ?? 0,
          'creditedAmount': row['credited_amount'] ?? 0,
          'totalAmount': row['total_amount'] ?? 0,
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// POST /supabase/coupons/validate
  ///
  /// Validates an affiliate coupon code (attribution-only, no side effects).
  /// Body: `{code}`. Returns `{valid, affiliateName}`. The affiliate name is
  /// public display info only â€” never contact or payout details.
  Future<Response> validateCoupon(Request request) async {
    try {
      final body = await request.readAsString();
      final data = body.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(body) as Map<String, dynamic>;
      final code = (data['code'] ?? '').toString().trim();
      if (code.isEmpty) {
        return Response.badRequest(body: '{"error":"code required"}');
      }
      final sb = await _supabase;
      final res = await sb.rpc(
        'validate_coupon',
        params: {'p_code': code},
      );
      if (res.error != null) {
        return Response.internalServerError(
            body: '{"error":"${res.error!.message}"}');
      }
      final rows = (res.data as List<dynamic>? ?? const []);
      final row =
          rows.isNotEmpty ? (rows.first as Map) : const <String, dynamic>{};
      return Response.ok(
        jsonEncode({
          'valid': row['valid'] ?? false,
          'affiliateName': row['affiliate_name'],
        }),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// POST /supabase/coupons/redeem
  ///
  /// Redeems an affiliate coupon code for a signed-in user. Body:
  /// `{code, user_id}`. The RPC validates the code atomically (status,
  /// expiry, redemption limit), increments the redemption count, and records
  /// the attribution ONCE per user. Returns `{status}` where status is one of:
  /// redeemed, already_redeemed, invalid, inactive, expired, limit_reached.
  Future<Response> redeemCoupon(Request request) async {
    try {
      final body = await request.readAsString();
      final data = body.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(body) as Map<String, dynamic>;
      final code = (data['code'] ?? '').toString().trim();
      final userId =
          (data['user_id'] ?? data['userId'] ?? '').toString().trim();
      if (code.isEmpty || userId.isEmpty) {
        return Response.badRequest(
            body: '{"error":"code and user_id required"}');
      }
      final sb = await _supabase;
      final res = await sb.rpc(
        'redeem_coupon',
        params: {'p_code': code, 'p_user_id': userId},
      );
      if (res.error != null) {
        return Response.internalServerError(
            body: '{"error":"${res.error!.message}"}');
      }
      return Response.ok(
        jsonEncode({'status': res.data}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }

  /// POST /supabase/referrers/bind
  ///
  /// Binds a signed-in user to an affiliate via a QR install-referrer code.
  /// Body: `{referrer_code, user_id}`. The RPC validates the code and records
  /// the immutable attribution ONCE per user. Returns `{status}` where status
  /// is one of: bound, already_bound, invalid.
  Future<Response> bindReferrer(Request request) async {
    try {
      final body = await request.readAsString();
      final data = body.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(body) as Map<String, dynamic>;
      final code = (data['referrer_code'] ?? '').toString().trim();
      final userId =
          (data['user_id'] ?? data['userId'] ?? '').toString().trim();
      if (code.isEmpty || userId.isEmpty) {
        return Response.badRequest(
            body: '{"error":"referrer_code and user_id required"}');
      }
      final sb = await _supabase;
      final res = await sb.rpc(
        'bind_affiliate_referral',
        params: {'p_referrer_code': code, 'p_user_id': userId},
      );
      if (res.error != null) {
        return Response.internalServerError(
            body: '{"error":"${res.error!.message}"}');
      }
      return Response.ok(
        jsonEncode({'status': res.data}),
        headers: {'content-type': 'application/json'},
      );
    } catch (e) {
      return Response.internalServerError(body: '{"error":"${e.toString()}"}');
    }
  }
}
