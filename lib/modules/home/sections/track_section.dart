import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:sangeet/collections/fake.dart';
import 'package:sangeet/collections/formatters.dart';
import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/components/track_card/home_card_row.dart';
import 'package:sangeet/components/track_card/home_track_card.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/modules/home/sections/home_section_layout.dart';
import 'package:sangeet/provider/audio_player/audio_player.dart';

/// A titled horizontal row of track cards used for the home screen sections
/// ("Newest Arrivals", "Top Trending"). Keeps the same card layout as the
/// "Recently played" row so every home section scrolls horizontally.
///
/// Shows the section title, then the first [pageSize] tracks. A "See More"
/// card reveals the next [pageSize] tracks on each tap until all tracks are
/// visible. Tapping a track starts playback of the whole section from that
/// track. Shows a compact skeleton while the tracks are loading.
///
/// The header shows a right arrow instead of the track count; tapping it calls
/// [onSeeAll] (which opens the full-screen section) when provided.
class HomeTrackSection extends HookConsumerWidget {
  final String title;
  final List<SangeetTrackObject> tracks;
  final bool isLoading;
  final VoidCallback? onSeeAll;

  /// Per-track play counts to show on the cards, or null for none.
  ///
  /// Only Top Trending passes this (owner's round-5 item 10: the count must be
  /// visible in that list). Every other shelf leaves it null, so its cards stay
  /// pixel-identical and no extra lookup happens.
  final Map<String, int>? playCounts;

  /// Number of tracks revealed per page.
  ///
  /// 10 is the app-wide "first page" for a shelf of tracks: the home rows, the
  /// "see all" screens, the deity screens, the album screens and Recently
  /// Played all reveal ten and then offer "see more", so a screen never opens
  /// on an endless wall of cards the listener has to scroll past.
  static const int pageSize = 10;

  const HomeTrackSection({
    super.key,
    required this.title,
    required this.tracks,
    this.isLoading = false,
    this.onSeeAll,
    this.playCounts,
  });

  @override
  Widget build(BuildContext context, ref) {
    final theme = Theme.of(context);
    final scale = theme.scaling;
    final visibleCount = useState(pageSize);

    if (isLoading) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Skeletonizer(
                enabled: true,
                child: Text(
                  title,
                  style: theme.typography.h4,
                ),
              ),
              const Gap(8),
              Skeletonizer(
                enabled: true,
                child: SizedBox(
                  height:
                      HomeSectionLayout.twoLineTrackRowHeight(context) +
                          HomeSectionLayout.skeletonHeadroom,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: 4,
                    separatorBuilder: (_, __) => const Gap(6),
                    itemBuilder: (context, index) => HomeTrackCard(
                      track: FakeData.track,
                      imageUrl: '',
                      onTap: () {},
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (tracks.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    final shown = tracks.take(visibleCount.value).toList();
    final hasMore = tracks.length > visibleCount.value;

    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            HomeCardRow(
              // These are TRACK cards: two reserved title lines and no album
              // line, so the row is sized to that card rather than to the
              // one-line album card the default fits.
              height: HomeSectionLayout.twoLineTrackRowHeight(context),
              header: Padding(
                padding: EdgeInsets.symmetric(horizontal: 16.0 * scale),
                child: Row(
                  children: [
                    Expanded(
                      child: DefaultTextStyle(
                        // Section titles use the listener's CHOSEN theme colour
                        // (the accent picked in Settings), not the plain
                        // foreground - owner request, 2026-12-09.
                        style: theme.typography.h4.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                        child: Text(title),
                      ),
                    ),
                    if (onSeeAll != null)
                      IconButton.ghost(
                        size: ButtonSize.small,
                        // ...and so does the "more" chevron beside it.
                        icon: Icon(
                          SangeetIcons.angleRight,
                          size: 18,
                          color: theme.colorScheme.primary,
                        ),
                        onPressed: onSeeAll,
                      ),
                  ],
                ),
              ),
              itemCount: shown.length + (hasMore ? 1 : 0),
              itemBuilder: (context, index) {
                if (hasMore && index == shown.length) {
                  return _SeeMoreCard(
                    onTap: () {
                      visibleCount.value += HomeTrackSection.pageSize;
                    },
                  );
                }
                final track = shown[index];
                final imageUrl =
                    track.album.images.smallest(ImagePlaceholder.albumArt);

                // One play action for the card and for its play control: this
                // list, from this track. Defined once so they cannot drift.
                Future<void> play() => ref
                    .read(audioPlayerProvider.notifier)
                    .load(tracks, initialIndex: index, autoPlay: true);

                return HomeTrackCard(
                  track: track,
                  imageUrl: imageUrl,
                  onTap: play,
                  onPlay: play,
                  // Play count, only where the caller supplies one (Top Trending).
                  // Rendered as a compact badge on the cover - see TrackCard's
                  // badgeText - so no other shelf changes in any way.
                  badgeText: switch (playCounts?[track.id]) {
                    final int count when count > 0 =>
                      '${compactNumberFormatter.format(count)} plays',
                    _ => null,
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// A "See More" card shown after the visible track cards. Tapping it reveals
/// the next page of cards.
class _SeeMoreCard extends StatelessWidget {
  final VoidCallback onTap;

  const _SeeMoreCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scale = theme.scaling;

    return Container(
      width: HomeSectionLayout.cardWidth * scale,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12 * scale),
        color: theme.colorScheme.card,
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.25),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                SangeetIcons.angleDown,
                size: 22 * scale,
                color: theme.colorScheme.primary,
              ),
              Gap(6 * scale),
              Text(
                context.l10n.see_more,
                textAlign: TextAlign.center,
                style: theme.typography.xSmall.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
