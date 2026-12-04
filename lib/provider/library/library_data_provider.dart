import 'dart:async';

import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/provider/server/server.dart';
import 'package:sangeet/services/audio_player/audio_player.dart';
import 'package:sangeet/services/dio/dio.dart';
import 'package:sangeet/services/sync/user_data_sync.dart';

/// Fetches data from the local stream server for the library screens.
///
/// The Supabase metadata plugin does not expose the developer's curated
/// playlists or the on-device user playlists (its `savedPlaylists` returns
/// empty), so these screens read directly from the local server, matching the
/// home screen pattern.

Uri _libraryUri(String path) {
  final port = SangeetMedia.serverPort;
  return Uri.parse('http://127.0.0.1:$port$path');
}

Future<dynamic> _getJson(Ref ref, String path) async {
  await ref.watch(serverProvider.future);
  await SangeetMedia.ensurePortReady();
  final response = await globalDio.get(
    _libraryUri(path).toString(),
    options: Options(
      validateStatus: (status) => status != null && status < 500,
      headers: {'accept': 'application/json'},
    ),
  );
  if (response.statusCode != 200) {
    throw Exception('Failed to fetch $path: ${response.statusCode}');
  }
  return response.data;
}

/// Playlists created by the user on this device (stored in the local drift DB).
final userPlaylistsProvider =
    FutureProvider<List<SangeetSimplePlaylistObject>>((ref) async {
  final data = await _getJson(ref, '/supabase/user-playlists');
  final items = (data['items'] as List<dynamic>? ?? [])
      .map((e) => SangeetSimplePlaylistObject.fromJson(
          Map<String, dynamic>.from(e as Map)))
      .toList();
  return items;
});

/// Every artist in the catalog with the number of songs they have.
final libraryArtistsProvider =
    FutureProvider<List<SangeetFullArtistObject>>((ref) async {
  final data = await _getJson(ref, '/supabase/artists');
  final items = (data['items'] as List<dynamic>? ?? [])
      .map((e) =>
          SangeetFullArtistObject.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();
  ref.keepAlive();
  return items;
});

/// Creates a user playlist in the local drift DB and refreshes the list.
Future<void> createUserPlaylist({
  required String name,
  String description = '',
}) async {
  await SangeetMedia.ensurePortReady();
  final port = SangeetMedia.serverPort;
  await globalDio.post(
    'http://127.0.0.1:$port/supabase/api/playlists',
    data: {'name': name, 'description': description},
    options: Options(
      validateStatus: (status) => status != null && status < 500,
      headers: {'content-type': 'application/json'},
    ),
  );
  // Mirror the new set to the account (consent-gated, best effort).
  unawaited(syncUserPlaylistsToAccount());
}

/// Adds a track to a user playlist in the local drift DB.
Future<void> addTrackToUserPlaylist(
  String playlistId,
  String trackId,
) async {
  await SangeetMedia.ensurePortReady();
  final port = SangeetMedia.serverPort;
  await globalDio.post(
    'http://127.0.0.1:$port/supabase/api/playlists/$playlistId/songs',
    data: {'track_id': trackId},
    options: Options(
      validateStatus: (status) => status != null && status < 500,
      headers: {'content-type': 'application/json'},
    ),
  );
  unawaited(syncUserPlaylistsToAccount());
}

/// Removes a track from a user playlist in the local drift DB.
Future<void> removeTrackFromUserPlaylist(
  String playlistId,
  String trackId,
) async {
  await SangeetMedia.ensurePortReady();
  final port = SangeetMedia.serverPort;
  await globalDio.delete(
    'http://127.0.0.1:$port/supabase/api/playlists/$playlistId/songs/$trackId',
    options:
        Options(validateStatus: (status) => status != null && status < 500),
  );
  unawaited(syncUserPlaylistsToAccount());
}

/// Deletes a user playlist from the local drift DB.
Future<void> deleteUserPlaylist(String playlistId) async {
  await SangeetMedia.ensurePortReady();
  final port = SangeetMedia.serverPort;
  await globalDio.delete(
    'http://127.0.0.1:$port/supabase/api/playlists/$playlistId',
    options:
        Options(validateStatus: (status) => status != null && status < 500),
  );
  unawaited(syncUserPlaylistsToAccount());
}

/// Tracks the user liked on this device (served from the local drift DB).
final likedSongsProvider =
    FutureProvider<List<SangeetTrackObject>>((ref) async {
  final data = await _getJson(ref, '/supabase/liked-songs/supabase');
  final items = (data as List<dynamic>? ?? [])
      .map((e) =>
          SangeetTrackObject.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();
  return items;
});

/// Whether the given track id is in the user's local liked songs.
final isLikedSongProvider = FutureProvider.autoDispose.family<bool, String>(
  (ref, trackId) async {
    final liked = await ref.watch(likedSongsProvider.future);
    return liked.any((t) => t.id == trackId);
  },
);

/// Adds a track to the local liked songs. Callers invalidate [likedSongsProvider].
Future<void> likeTrack(String trackId) async {
  await SangeetMedia.ensurePortReady();
  final port = SangeetMedia.serverPort;
  await globalDio.post(
    'http://127.0.0.1:$port/supabase/liked-songs',
    data: {'track_id': trackId},
    options: Options(
      validateStatus: (status) => status != null && status < 500,
      headers: {'content-type': 'application/json'},
    ),
  );
  unawaited(UserDataSync.instance.setLike(trackId, true));
}

/// Removes a track from the local liked songs. Callers invalidate [likedSongsProvider].
Future<void> unlikeTrack(String trackId) async {
  await SangeetMedia.ensurePortReady();
  final port = SangeetMedia.serverPort;
  await globalDio.delete(
    'http://127.0.0.1:$port/supabase/liked-songs/$trackId',
    options:
        Options(validateStatus: (status) => status != null && status < 500),
  );
  unawaited(UserDataSync.instance.setLike(trackId, false));
}

/// Uploads the device's playlists to the account, in the shape the server's
/// `user_replace_playlists` contract expects.
///
/// The whole set is exported and replaced in one request: the server's PUT is a
/// full replace, so sending a delta would delete the playlists it did not
/// mention. Reads the local drift tables through the in-app server (the same
/// source the library screen renders), so what is uploaded is exactly what the
/// listener sees.
///
/// Never throws and never blocks the caller's UI path: every mutation calls it
/// fire-and-forget, and a failure is simply retried by the next mutation.
Future<void> syncUserPlaylistsToAccount() async {
  if (!UserDataSync.instance.hasConsent) return;
  try {
    await SangeetMedia.ensurePortReady();
    final port = SangeetMedia.serverPort;
    final response = await globalDio.get(
      'http://127.0.0.1:$port/supabase/user-playlists/export',
      options: Options(
        validateStatus: (status) => status != null && status < 500,
        headers: {'accept': 'application/json'},
      ),
    );
    if (response.statusCode != 200) return;
    final body = response.data;
    if (body is! Map) return;
    final raw = body['playlists'];
    if (raw is! List) return;
    final playlists = <Map<String, dynamic>>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final name = entry['name']?.toString() ?? '';
      if (name.isEmpty) continue;
      final ids = entry['trackIds'];
      playlists.add({
        'name': name,
        'trackIds': [
          if (ids is List)
            for (final id in ids)
              if (id?.toString().isNotEmpty ?? false) id.toString(),
        ],
      });
    }
    await UserDataSync.instance.syncPlaylists(playlists);
  } catch (_) {
    // Best effort: the local store already holds the truth.
  }
}
