import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:sangeet/services/audio_player/audio_player.dart';
import 'package:sangeet/services/dio/dio.dart';

/// The admin's "push to the end of Newest Arrivals" list, in display order.
///
/// ## What it is for
/// Newest Arrivals is ordered by release date, newest first. The owner wanted the
/// admin to be able to push SOME tracks to the last of that chronological list -
/// e.g. a track added late that should not lead the shelf. `tracks.featured_order`
/// already lifts a track to the FRONT; this is the mirror.
///
/// ## Where it lives
/// One JSON array under `app_settings['newest_arrivals_pushed_last']`, written by the
/// admin server (`PUT /api/admin/newest-last`) and read here through the app's own
/// server (`GET /supabase/newest-order`). It reuses the key/value table the wallpaper
/// and the social icons already use, so the feature needed **no migration**, and
/// nothing had to be added to a freezed catalogue model.
///
/// An empty list is the normal state and means plain chronological order.
final newestPushedLastProvider = FutureProvider<List<String>>((ref) async {
  try {
    await SangeetMedia.ensurePortReady();
    final response = await globalDio.get(
      'http://127.0.0.1:${SangeetMedia.serverPort}/supabase/newest-order',
      options: Options(
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    if (response.statusCode != 200) return const <String>[];
    return parseNewestPushedLast(response.data);
  } catch (_) {
    // Unreachable server / malformed body: nothing pushed. The shelf then renders in
    // plain chronological order, which is the correct fallback and never an error.
    return const <String>[];
  }
});

/// Parses `{ids: [...]}` into the ordered id list.
///
/// Pure, so the ordering rule can be tested without a server. Blank ids are dropped
/// and the first occurrence wins: a duplicate would otherwise make the same track
/// occupy two positions.
List<String> parseNewestPushedLast(Object? body) {
  if (body is! Map) return const <String>[];
  final raw = body['ids'];
  if (raw is! List) return const <String>[];

  final out = <String>[];
  final seen = <String>{};
  for (final item in raw) {
    final id = item?.toString().trim() ?? '';
    if (id.isEmpty) continue;
    if (!seen.add(id)) continue;
    out.add(id);
    if (out.length >= 200) break;
  }
  return out;
}
