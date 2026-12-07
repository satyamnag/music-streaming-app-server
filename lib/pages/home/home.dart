import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart' as material;
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shadcn_flutter/shadcn_flutter_extension.dart';
import 'package:sangeet/collections/routes.gr.dart';
import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/components/fallbacks/error_box.dart';
import 'package:sangeet/components/notifications/notification_bell.dart';
import 'package:sangeet/models/database/database.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/modules/home/sections/albums.dart';
import 'package:sangeet/modules/home/sections/content_language_chip.dart';
import 'package:sangeet/modules/home/sections/content_language_picker.dart';
import 'package:sangeet/modules/home/sections/language_songs.dart';
import 'package:sangeet/modules/home/sections/playlists.dart';
import 'package:sangeet/modules/home/sections/recent_tracks.dart';
import 'package:sangeet/modules/home/sections/featured_playlist_chips.dart';
import 'package:sangeet/modules/home/sections/featured_playlists.dart';
import 'package:sangeet/modules/home/sections/home_wallpaper.dart';
import 'package:sangeet/modules/home/sections/specials.dart';
import 'package:sangeet/modules/home/sections/specials_carousel.dart';
import 'package:sangeet/modules/home/sections/track_section.dart';
import 'package:sangeet/pages/home/home_see_all.dart';
import 'package:sangeet/components/titlebar/titlebar.dart';
import 'package:sangeet/extensions/constrains.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/provider/content_language/content_language_provider.dart';
import 'package:sangeet/provider/history/recent_tracks.dart';
import 'package:sangeet/provider/home_tracks/home_tracks.dart';
import 'package:sangeet/provider/user_preferences/user_preferences_provider.dart';
import 'package:sangeet/services/catalog_cache/catalog_cache.dart';
import 'package:sangeet/services/image_cache/artwork_precache.dart';
import 'package:sangeet/utils/platform.dart';

@RoutePage()
class HomePage extends HookConsumerWidget {
  static const name = "home";
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final theme = Theme.of(context);
    final controller = useScrollController();
    final mediaQuery = MediaQuery.of(context);
    final layoutMode =
        ref.watch(userPreferencesProvider.select((s) => s.layoutMode));
    final sectionsAsync = ref.watch(homeSectionsProvider);
    // Fire-and-forget: pre-warm stream URLs so tapping a song starts instantly.
    ref.watch(prewarmHomeStreamsProvider);
    // Fire-and-forget, same pattern for artwork: pull the wallpaper, the
    // carousel banners and the first screenful of covers into the disk cache
    // once the home data resolves, so a reader on a weak connection is not
    // looking at placeholders on every visit. Bounded and best-effort - see
    // lib/services/image_cache/artwork_precache.dart.
    ref.watch(precacheHomeArtworkProvider);

    // Admin-managed home wallpaper. Null (unset, table absent, or a failed
    // fetch) simply renders the normal themed background.
    final wallpaperUrl = ref.watch(homeWallpaperProvider).valueOrNull;
    final hasWallpaper = wallpaperUrl != null && wallpaperUrl.isNotEmpty;
    // Drives which shelf takes the slot under Featured Playlists: Recently Played
    // when the user has history, Albums when they do not. Read here rather than
    // inside the section so the DECISION is made in one place.
    final recentlyPlayed =
        ref.watch(recentlyPlayedTracksProvider).asData?.value ??
            const <SangeetTrackObject>[];

    // FIRST-RUN LANGUAGE CHOICE (once per install, and only once the catalogue has
    // actually loaded).
    //
    // Gating on `sections != null` is what keeps it safe: on a cold start, or with
    // no connection, the home screen paints exactly as before and the prompt simply
    // waits. It is never shown again after a choice (either way) because
    // `contentLanguageDecidedProvider` is persisted in SharedPreferences, so
    // "I chose All languages" cannot look like "never asked".
    //
    // Deferred by a frame: showing a dialog during build would mutate the navigator
    // while the first stack is still assembling.
    final decided = ref.watch(contentLanguageDecidedProvider);
    final catalogueLoaded = sectionsAsync.asData?.value != null;
    useEffect(() {
      if (!catalogueLoaded || decided) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        showContentLanguagePicker(context, firstRun: true);
      });
      return null;
    }, [catalogueLoaded, decided]);

    // HOW TALL THE WALLPAPER IS PAINTED.
    //
    // `HomeWallpaper.heightFor` stays the DESIGN height of the artwork
    // (135dp on a 360x800 phone). The painted band is 1.6x that, so the
    // featured banner sits on the artwork's lower third instead of below it —
    // and it is capped by the same maxHeightFraction the design already
    // documents, so a tall tablet cannot end up with a band that crowds the
    // shelves out.
    //
    // 1.6 was chosen from MEASUREMENT, not taste. On this phone the banner's top
    // edge sits at 181.5dp, so 1.6 x 135 = 216dp is clamped to the 204dp cap and
    // leaves 42.5dp of overlap — 31%, still under the third the owner asked for.
    // That last sliver comes from `bannerLift` below, taking the total to ~53dp
    // (39% measured on the device).
    final designBandHeight = HomeWallpaper.heightFor(mediaQuery.size);
    final bandCap = mediaQuery.size.height * HomeWallpaper.maxHeightFraction;
    final wantedBandHeight = designBandHeight * 1.6;
    final paintedBandHeight =
        wantedBandHeight > bandCap ? bandCap : wantedBandHeight;

    // Extra lift for the carousel, in logical pixels. Small on purpose: it only has
    // to close the last few dp between the capped band and the third-of-the-band
    // target, and a larger shift would start pulling the banner's pagination dots
    // toward the shelf below.
    const double bannerLift = 10;

    // The header rides ON the wallpaper, so over artwork its text and icons are
    // white with a shadow. With no wallpaper the page background is the light
    // themed surface, where white would be invisible — so there it keeps the
    // theme's foreground colour. One rule, and the header can never end up
    // unreadable in either state.
    //
    // The shadow is doing the work the removed scrim used to do: it darkens the
    // glyph edges only, instead of washing a grey film over the whole artwork.
    final headerColor =
        hasWallpaper ? Colors.white : theme.colorScheme.foreground;
    final headerShadows = hasWallpaper
        ? const [
            Shadow(
                color: Color(0xCC000000),
                blurRadius: 5,
                offset: Offset(0, 1.5)),
          ]
        : const <Shadow>[];

    return PopScope(
      canPop: !kIsAndroid,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || !kIsAndroid) return;
        confirmExit(context);
      },
      child: SafeArea(
        bottom: false,
        child: Scaffold(
          headers: [
            if (kTitlebarVisible) const TitleBar(height: 30),
          ],
          child: material.RefreshIndicator.adaptive(
            // Theme the Material refresh spinner so it matches the app instead
            // of rendering the default grey overlay on pull-down.
            color: context.theme.colorScheme.primary,
            backgroundColor: context.theme.colorScheme.background,
            onRefresh: () async {
              // Pull-to-refresh means "show me what is live NOW", so the
              // catalogue cache is dropped before the providers below reload.
              // Without this the reload would be answered from the cache that
              // keeps every other screen instant, and a deliberate refresh
              // would appear to do nothing.
              await CatalogCache.instance.clear();
              ref.invalidate(homeTracksProvider);
              ref.invalidate(homeSectionsProvider);
              ref.invalidate(recentlyPlayedTracksProvider);
            },
            child: CustomScrollView(
              controller: controller,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                // The wallpaper, the header row and the carousel are ONE block.
                //
                // The wallpaper is not the app bar's background any more: it is a
                // full-width band behind this whole block, so the carousel sits
                // ON the artwork the way the design shows, with the header above
                // it. Because it is a single sliver, scrolling moves the
                // wallpaper, the logo, the title, the icons and the carousel up
                // the screen together and none of them is pinned.
                SliverToBoxAdapter(
                  child: ConstrainedBox(
                    // At least the wallpaper's own band height, so the artwork
                    // still reads as a band rather than a thin strip when no
                    // shelf has any tracks and the carousel collapses to nothing.
                    constraints: BoxConstraints(
                      minHeight: wallpaperUrl == null ? 0 : paintedBandHeight,
                    ),
                    child: Stack(
                      children: [
                        if (wallpaperUrl != null)
                          // The band, NOT the whole block. The artwork used to be
                          // `Positioned.fill`, which stretched it behind the
                          // carousel as well and made it as tall as the header and
                          // the carousel together (~273dp on a 360x800 phone) —
                          // far more of the screen than the band it is meant to
                          // be. It is now a bounded band anchored to the top, so
                          // the header row sits on the artwork and the carousel
                          // sits below it.
                          //
                          // It is painted at `paintedBandHeight` rather than the
                          // bare design height so the featured banner overlaps the
                          // band's LOWER THIRD, as the owner's design shows: the
                          // banner top sits at ~175dp and the band now reaches
                          // ~222dp, i.e. 47dp of overlap on this device (35% of the
                          // design height). Growing the ARTWORK is deliberate —
                          // raising the carousel instead would put its transparent
                          // slide box over the header row and the pager would eat
                          // taps meant for the header.
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            height: paintedBandHeight,
                            child: HomeWallpaper(url: wallpaperUrl),
                          ),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (mediaQuery.smAndDown ||
                                layoutMode == LayoutMode.compact) ...[
                              _HomeHeaderRow(
                                color: headerColor,
                                shadows: headerShadows,
                              ),
                              // The content-language selector, right-aligned ON the
                              // wallpaper, tucked just under the search and bell
                              // icons - the owner's reference layout. It is inside
                              // this same condition as the header row because the
                              // wide/desktop layout renders no header row at all,
                              // and a lone pill up there would look stranded.
                              //
                              // RAISED 26dp with a Transform, not by shrinking the
                              // gap: Transform moves the pill AND its hit box
                              // together, so it stays tappable, while the layout
                              // space it occupies is unchanged — nothing below it
                              // (the carousel or the shelves) shifts by a pixel.
                              Transform.translate(
                                offset: const Offset(0, -26),
                                child: const Padding(
                                  padding: EdgeInsets.only(right: 16, top: 2),
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: ContentLanguageChip(),
                                  ),
                                ),
                              ),
                            ] else if (kIsMacOS)
                              const Gap(10),
                            // The carousel paints no background of its own, so
                            // whatever is behind it shows through: now the wallpaper
                            // band, which is painted deliberately taller so the
                            // banner sits ON the artwork.
                            //
                            // LIFTED `bannerLift` so the first card clears the band by
                            // at least a third of the design height (measured 30.4%
                            // without it, 39% with it). The SizedBox reports the
                            // REDUCED height and the Transform paints the child that
                            // much higher, so the two cancel: the banner overlaps the
                            // artwork and everything below keeps its exact position.
                            //
                            // Guarded on the data: `HomeSpecialsCarousel` collapses to
                            // a zero-height box when there are no specials, and forcing
                            // a fixed height there would leave a dead gap on a home
                            // screen with no carousel.
                            if (ref.watch(homeSpecialsProvider).isEmpty)
                              const HomeSpecialsCarousel()
                            else
                              SizedBox(
                                height: (HomeSpecialsCarousel.slideHeight + 8) *
                                        theme.scaling -
                                    bannerLift,
                                child: Transform.translate(
                                  offset: const Offset(0, -bannerLift),
                                  child: const HomeSpecialsCarousel(),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                // Featured Playlists sit DIRECTLY under the carousel, as close to
                // it as the layout allows — the two are one block visually, so the
                // gap is the minimum the carousel's own slide margin leaves rather
                // than a section break.
                const SliverGap(2),
                // Collapses to nothing when no chip has matching tracks.
                const FeaturedPlaylistChips(),
                // Recently Played sits right under the chips when the listener
                // has history; Albums is ALWAYS rendered beneath it — below
                // Recently Played when there is history, directly under Featured
                // Playlists when there is not. Albums is the catalogue's front
                // shelf and must never vanish, so the condition only decides
                // whether Recently Played takes the slot above it.
                if (recentlyPlayed.isNotEmpty)
                  const HomeRecentlyPlayedTracksSection(),
                ...switch (sectionsAsync) {
                  AsyncData(value: final sections) => [
                      HomeAlbumsSection(albums: sections.albums),
                    ],
                  _ => [const HomeAlbumsSection(albums: [])],
                },
                const HomePlaylistsSection(),
                ...switch (sectionsAsync) {
                  AsyncData(value: final sections) => [
                      HomeLanguageSongsSections(languages: sections.languages),
                      HomeTrackSection(
                        title: context.l10n.newest_arrivals,
                        tracks: sections.newestArrivals,
                        onSeeAll: () {
                          context.navigateTo(
                            HomeSeeAllRoute(
                              kind: HomeSeeAllKind.newestArrivals,
                            ),
                          );
                        },
                      ),
                      HomeTrackSection(
                        title: context.l10n.top_trending,
                        tracks: sections.topTrending,
                        onSeeAll: () {
                          context.navigateTo(
                            HomeSeeAllRoute(
                              kind: HomeSeeAllKind.topTrending,
                            ),
                          );
                        },
                      ),
                    ],
                  AsyncLoading() => [
                      const HomeLanguageSongsSections(languages: []),
                      HomeTrackSection(
                        title: context.l10n.newest_arrivals,
                        tracks: const [],
                        isLoading: true,
                      ),
                    ],
                  AsyncError(error: final error) => [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 16.0 * theme.scaling,
                            vertical: 8,
                          ),
                          child: ErrorBox(
                            error: error,
                            onRetry: () {
                              ref.invalidate(homeSectionsProvider);
                            },
                          ),
                        ),
                      ),
                    ],
                  _ => [
                      const HomeLanguageSongsSections(languages: []),
                      HomeTrackSection(
                        title: context.l10n.newest_arrivals,
                        tracks: const [],
                        isLoading: true,
                      ),
                    ],
                },
                SliverToBoxAdapter(
                  // Reserve the floating footer. This deliberately uses the
                  // shared `context.bottomPlayerReserve` (which has a floor of
                  // the real footer stack) instead of recomputing
                  // `paddingOf.bottom + 12` here: that inline form had NO floor,
                  // so on this route it could come out far short of the mini
                  // player + navigation bar and the last shelf (Top Trending /
                  // Albums) was hidden behind the player.
                  child: SizedBox(height: context.bottomPlayerReserve),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Shows a confirmation dialog before the Android back button exits the app.
  /// The app only exits after the user confirms; cancelling keeps them in the
  /// app.
  static Future<void> confirmExit(BuildContext context) async {
    final exit = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Exit Soulful Bhakti?'),
        content: const Text(
          'Are you sure you want to exit Soulful Bhakti?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Exit'),
          ),
        ],
      ),
    );
    if (exit == true) {
      SystemNavigator.pop();
    }
  }
}

/// The home screen's header row: the brand mark and the two actions (search and
/// the notifications bell), drawn over the wallpaper.
///
/// The account has no entry point here any more: it lives in the bottom bar's
/// Profile tab, which shows the listener's photo once signed in.
///
/// It replaces a `SliverAppBar` because the header had to become part of the
/// wallpaper block: the artwork runs behind the header AND the carousel, so the
/// header can no longer be a bar of its own with the wallpaper behind it. It is
/// 80dp tall (taller than `kToolbarHeight`'s 56) so the 72dp wordmark renders at
/// its real size, contents flush to the leading edge.
///
/// [color] and [shadows] come from the caller, which derives them from whether a
/// wallpaper is configured: white with a shadow over artwork, the theme's
/// foreground on the plain page surface, where white would be invisible.
class _HomeHeaderRow extends StatelessWidget {
  final Color color;
  final List<Shadow> shadows;

  const _HomeHeaderRow({
    required this.color,
    required this.shadows,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      // The row holds the logo (32dp) and the 72dp wordmark vertically; this is
      // tall enough for both plus a small breathing margin, instead of the
      // previous kToolbarHeight (56) which would have FittedBox-scaled the 72dp
      // wordmark back down and silently undone the 3x enlargement.
      height: 80,
      child: Row(
        children: [
          const SizedBox(width: 12),
          // THE BRAND LOCKUP, shown whole.
          //
          // This slot used to hold `sangeet-logo.png` — the FULL lockup (SB mark +
          // "Soulful Bhakti" + "Songs") — clipped into a 32dp CIRCLE with
          // BoxFit.cover. A circular crop of a square lockup keeps only its
          // centre, so the name and "Songs" were cut away entirely and what
          // survived was a 32dp smudge. That is exactly what the owner reported:
          // "so tiny that the user can not read the text ... or recognise the
          // icon". No size of a CIRCULAR crop can show that text — the crop was
          // the bug, not just the scale.
          //
          // It is now drawn UNCLIPPED (`contain`, so nothing is ever cut) at 56dp,
          // where "Soulful Bhakti" renders at ~11dp and "Songs" at ~7dp — legible
          // at arm's length — and the mark itself is unmistakable.
          SizedBox(
            width: 56,
            height: 56,
            child: Image.asset(
              'assets/branding/sangeet-logo.png',
              fit: BoxFit.contain,
              // The lockup is downscaled ~9x from its 494px source here; the
              // default low filter visibly softens the lettering at that ratio.
              filterQuality: FilterQuality.medium,
              // Keeps the previous frame while the asset decodes, so the very
              // first frame of a cold start cannot flash an empty slot.
              gaplessPlayback: true,
            ),
          ),
          const Gap(6),
          // FittedBox(scaleDown) rather than an ellipsis. The wordmark IS the
          // app's identity on its own home screen, and `Expanded` + ellipsis
          // truncated it to "Soulful B..." on a 360dp phone, where the name, the
          // logo and three action icons together need slightly more width than
          // the row has. Scaling down keeps the whole name at every width, and
          // only scales when it must, so nothing changes when there is room.
          Expanded(
            // scaleDown keeps the whole wordmark visible at every width — it
            // only shrinks, as a last resort, on a screen so narrow that the row
            // physically cannot hold it: never cropped, never truncated, never
            // wrapped. The scale is exactly 1.0 whenever the name fits.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              // The admin-uploaded "Soulful Bhakti" ornate logo, displayed
              // UNEDITED as exported. It already carries a real transparent
              // background, so nothing is done to it here.
              //
              // The HEIGHT is deliberately unchanged from the previous asset
              // (72 * 0.15 * 5 = 54dp): the admin confirmed that on-screen size
              // is exactly right and only the artwork was to be swapped.
              // `BoxFit.contain` preserves the PNG's own aspect ratio and never
              // distorts it.
              child: Image.asset(
                'assets/branding/soulful-bhakti-ornate-white-logo.png',
                height: 72 * 0.15 * 5,
                fit: BoxFit.contain,
                // Placeholder so the FittedBox has dimensions before decode.
                gaplessPlayback: true,
              ),
            ),
          ),
          // Actions: search, then the account avatar. Search moved into this
          // header when the bottom bar became Home / Library / My Bhakti /
          // Profile — the reference design puts search at the top right — so it
          // keeps a one-tap entry from the home screen.
          const Gap(10),
          IconButton.ghost(
            icon: Icon(
              SangeetIcons.search,
              size: 20,
              color: color,
              shadows: shadows,
            ),
            onPressed: () {
              context.navigateTo(const SearchRoute());
            },
          ),
          const Gap(10),
          // Notifications: the OneSignal push + in-app-message inbox, with the
          // unseen count on the bell. Sits right of search, as in the reference.
          NotificationBell(color: color, shadows: shadows),
          // The account entry point lives ONLY in the bottom bar's Profile tab
          // now (which shows the listener's photo once signed in). The avatar
          // that used to sit here opened a profile popup, and the popup is gone:
          // the profile is a full screen, so a second, smaller doorway to the
          // same account next to the brand mark was redundant.
          const Gap(10),
        ],
      ),
    );
  }
}
