import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/provider/database/database.dart';
import 'package:sangeet/provider/home_tracks/home_tracks.dart';
import 'package:sangeet/services/history/recent_plays_sync.dart';
import 'package:sangeet/services/logger/logger.dart';

/// Recently played **tracks** (distinct by track id, newest occurrence first),
/// limited to 10. Built on the existing `history_table` and exposed as an
/// auto-updating watch so the home "Recently played" row stays live as the
/// user listens. Mirrors the query style in `recent.dart` (playlists/albums).
class RecentlyPlayedTracksNotifier
    extends AsyncNotifier<List<SangeetTrackObject>> {
  @override
  build() async {
    final database = ref.watch(databaseProvider);

    final query = database.customSelect(
      '''
      WITH RankedHistory AS (
        SELECT *,
          ROW_NUMBER() OVER (PARTITION BY item_id ORDER BY created_at DESC) AS rn
        FROM history_table
        WHERE type = 'track'
      )
      SELECT data
      FROM RankedHistory
      WHERE rn = 1
      ORDER BY created_at DESC
      LIMIT 10
      ''',
      readsFrom: {database.historyTable},
    );

    final subscription = query.watch().listen((event) async {
      try {
        final items = event
            .map((row) => jsonDecode(row.read<String>('data'))
                as Map<String, dynamic>)
            .map((d) => SangeetTrackObject.fromJson(d))
            .toList();
        state = AsyncData(items);
      } catch (e, stack) {
        AppLogger.reportError(e, stack);
      }
    });

    ref.onDispose(() => subscription.cancel());

    final rows = await query.get();
    return rows
        .map((row) =>
            jsonDecode(row.read<String>('data')) as Map<String, dynamic>)
        .map((d) => SangeetTrackObject.fromJson(d))
        .toList();
  }
}

final recentlyPlayedTracksProvider = AsyncNotifierProvider<
    RecentlyPlayedTracksNotifier, List<SangeetTrackObject>>(
  () => RecentlyPlayedTracksNotifier(),
);

/// The ACCOUNT's recently played tracks, mapped onto the live catalogue.
///
/// Used only when the device has no local history of its own (a fresh install, a
/// reinstall, or a second device). The local history stays primary because it is
/// instant and offline; this exists so the screen matches the web app for the same
/// account instead of showing an empty state (owner's round-5 items 11 and 12).
///
/// Deliberately a separate provider rather than part of
/// [recentlyPlayedTracksProvider]: that notifier keeps a live database
/// subscription, and mixing a remote fallback into it would let an empty local
/// event overwrite fetched history.
final accountRecentPlaysProvider =
    FutureProvider<List<SangeetTrackObject>>((ref) async {
  final ids = await RecentPlaysSync.instance.fetch();
  if (ids.isEmpty) return const [];

  final catalog = await ref.watch(homeTracksProvider.future);
  final byId = {for (final t in catalog) t.id: t};
  // Server order is the playback order: most recently played first. Unknown ids
  // (a track removed from the catalogue) are skipped rather than shown blank.
  return [
    for (final id in ids)
      if (byId[id] != null) byId[id]!,
  ];
});