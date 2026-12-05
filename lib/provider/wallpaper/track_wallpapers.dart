import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:sangeet/provider/server/server.dart';
import 'package:sangeet/services/audio_player/audio_player.dart';
import 'package:sangeet/services/dio/dio.dart';

/// One admin-uploaded phone wallpaper for a track.
class TrackWallpaper {
  final String id;

  /// Ready-to-load CDN URL (the storage key is resolved on the in-app server).
  final String url;

  /// Pixel size as uploaded. 0 when the admin tooling did not report it.
  final int width;
  final int height;

  const TrackWallpaper({
    required this.id,
    required this.url,
    this.width = 0,
    this.height = 0,
  });

  static TrackWallpaper? fromJson(Object? json) {
    if (json is! Map) return null;
    final url = json['url']?.toString() ?? '';
    if (url.isEmpty) return null;
    return TrackWallpaper(
      id: json['id']?.toString() ?? url,
      url: url,
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
    );
  }
}

/// The wallpapers for ONE track, fetched when the sheet opens.
///
/// `autoDispose` so closing the sheet releases the list; reopening costs one small
/// request. An empty list is a normal answer (no wallpapers yet, or the migration
/// not applied), and the control that opens this sheet is not rendered at all in
/// that case.
final trackWallpapersProvider = FutureProvider.autoDispose
    .family<List<TrackWallpaper>, String>((ref, trackId) async {
  if (trackId.isEmpty) return const [];
  try {
    await ref.watch(serverProvider.future);
    await SangeetMedia.ensurePortReady();
    final response = await globalDio.get(
      'http://127.0.0.1:${SangeetMedia.serverPort}/supabase/track-wallpapers/$trackId',
      options: Options(
        validateStatus: (status) => status != null && status < 500,
        headers: {'accept': 'application/json'},
      ),
    );
    if (response.statusCode != 200) return const [];
    final body = response.data;
    if (body is! Map) return const [];
    final raw = body['items'];
    if (raw is! List) return const [];
    return [
      for (final entry in raw) TrackWallpaper.fromJson(entry),
    ].whereType<TrackWallpaper>().toList();
  } catch (_) {
    // Never surface an error for a cosmetic feature; the button simply hides.
    return const [];
  }
});
