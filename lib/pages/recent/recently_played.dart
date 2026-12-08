import 'package:auto_route/auto_route.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/components/button/back_button.dart';
import 'package:sangeet/components/titlebar/titlebar.dart';
import 'package:sangeet/components/track_card/track_grid_section.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/provider/history/recent_tracks.dart';
import 'package:sangeet/provider/home_tracks/home_tracks.dart';

/// A full-screen list of all recently played tracks.
///
/// Reached from the clock icon on the home "Recently Played" section header.
/// Shows the listening history, most recent first, as the SAME shared track
/// cards the home rows and the deity/top-trending screens use — ten at a time
/// with a "see more" button. Tapping a track starts playback of the whole list
/// from that track.
@RoutePage()
class RecentlyPlayedPage extends HookConsumerWidget {
  const RecentlyPlayedPage({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final history = ref.watch(recentlyPlayedTracksProvider);
    final localTracks = history.asData?.value ?? const <SangeetTrackObject>[];

    // Account fallback (owner's round-5 items 11 and 12).
    //
    // The local database only knows what THIS install has played, so a fresh
    // install or a second device showed "no tracks" even though the web app showed
    // the account's history. When there is no local history the screen reads the
    // account's plays instead. The local list stays primary and is never replaced.
    final account = localTracks.isEmpty
        ? ref.watch(accountRecentPlaysProvider)
        : const AsyncValue<List<SangeetTrackObject>>.data([]);
    final accountTracks = account.asData?.value ?? const <SangeetTrackObject>[];
    final tracks = localTracks.isNotEmpty ? localTracks : accountTracks;

    final theme = Theme.of(context);

    // Play the LIVE CATALOGUE object where one exists, not the history snapshot.
    //
    // History rows are snapshots taken when a track was last played, so they hold
    // none of the admin-configured fields (the mini player background, the card
    // colours). Loading them made the mini player fall back to the theme even when
    // the track HAD a colour set in the admin. The same resolution is done on the
    // home shelf's Recently Played row, so the two agree.
    final catalog = ref.watch(homeTracksProvider).asData?.value ?? const [];
    final byId = {for (final t in catalog) t.id: t};
    final playable = [for (final t in tracks) byId[t.id] ?? t];

    // While the ACCOUNT's history is being fetched, show the spinner rather than
    // "no tracks": telling a listener their history is empty and then filling the
    // screen a moment later is worse than a beat of loading.
    final stillLoading = tracks.isEmpty && account.isLoading;

    return SafeArea(
      bottom: false,
      child: Scaffold(
        headers: [
          TitleBar(
            leading: const [BackButton()],
            title: Text(context.l10n.recently_played),
          ),
        ],
        child: stillLoading
            ? const Center(child: CircularProgressIndicator())
            : tracks.isEmpty
                ? Center(
                    child: Text(
                      context.l10n.no_tracks,
                      style: theme.typography.base.copyWith(
                        color: theme.colorScheme.mutedForeground,
                      ),
                    ),
                  )
                : CustomScrollView(
                    slivers: [
                      // The shared card grid: the same anatomy as "Top Trending",
                      // the deity screens and the album screens, ten tracks and
                      // then "see more".
                      TrackGridSection(tracks: playable),
                      SliverToBoxAdapter(
                        child: SizedBox(height: context.bottomPlayerReserve),
                      ),
                    ],
                  ),
      ),
    );
  }
}
