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
import 'package:sangeet/provider/library/library_data_provider.dart';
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
import 'package:sangeet/provider/auth/clerk_auth_provider.dart';
import 'package:sangeet/provider/content_language/content_language_provider.dart';
import 'package:sangeet/provider/history/recent_tracks.dart';
import 'package:sangeet/provider/home_tracks/home_tracks.dart';
import 'package:sangeet/provider/user_preferences/user_preferences_provider.dart';
import 'package:sangeet/services/catalog_cache/catalog_cache.dart';
import 'package:sangeet/services/content_language/content_language_sync.dart';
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
    // Restore the account's liked songs once signed in (item 18). A side-effect
    // provider, watched here the same way the stream prewarm is.
    ref.watch(likedSongsRestoreProvider);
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

    // CONTENT-LANGUAGE PROMPT, DRIVEN BY SIGN-IN.
    //
    // The owner's rule, implemented literally:
    //  * a signed-OUT listener is NEVER shown the prompt automatically - the app
    //    simply uses "All languages" - and it only opens when they tap the
    //    language chip (or the Settings row);
    //  * after a SUCCESSFUL sign-in the prompt appears once if nothing is stored
    //    for that account, and the choice is saved to the account
    //    (`user_profiles.content_language`) so it follows them to another device;
    //  * a returning account keeps the language it saved and is not asked again;
    //  * a choice made BEFORE signing in is uploaded instead of being discarded.
    //
    // Gating on `catalogueLoaded` keeps it safe on a cold start or with no
    // connection: the home screen paints exactly as before and the prompt waits.
    // Deferred by a frame: showing a dialog during build would mutate the
    // navigator while the first frame is still assembling.
    final decided = ref.watch(contentLanguageDecidedProvider);
    final catalogueLoaded = sectionsAsync.asData?.value != null;
    final signedIn = ref.watch(clerkAuthProvider).valueOrNull?.signedIn == true;
    final languageAccountChecked = useRef(false);
    useEffect(() {
      if (!catalogueLoaded || !signedIn || languageAccountChecked.value) {
        return null;
      }
      languageAccountChecked.value = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!context.mounted) return;

        final stored = await ContentLanguageSync.instance.fetch();
        if (!context.mounted) return;

        // A returning account: adopt what it saved, and do not ask again.
        if (stored != null && !ref.read(contentLanguageDecidedProvider)) {
          await ref
              .read(contentLanguageProvider.notifier)
              .select(stored, pushToAccount: false);
          if (!context.mounted) return;
          ref.read(contentLanguageDecidedProvider.notifier).state = true;
          return;
        }

        // Already chosen on this device before signing in: keep that choice by
        // uploading it, rather than overwriting it with the account's old value.
        if (ref.read(contentLanguageDecidedProvider)) {
          await ContentLanguageSync.instance
              .save(ref.read(contentLanguageProvider));
          return;
        }

        // First sign-in with nothing stored: the prompt the owner asked for.
        showContentLanguagePicker(context, firstRun: true);
      });
      return null;
    }, [catalogueLoaded, signedIn, decided]);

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

    // Extra lift for the carousel, in logical pixels. It closes the last few dp
    // between the capped band and the third-of-the-band target, AND (since the
    // header grew from 80 to 96 to fit the 84dp brand lockup) absorbs that 16dp
    // so the banner keeps the exact Y - and therefore the exact measured overlap
    // with the wallpaper band - that the design was tuned to. Raising it here
    // moves only the painted carousel; the SizedBox below subtracts the same
    // amount, so everything under it stays put.
    const double bannerLift = 26;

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
                                // 42, not 26: the header grew by 16dp (80 -> 96)
                                // for the larger brand lockup, and this keeps the
                                // pill at the same absolute Y - tucked just under
                                // the search and bell icons, exactly as before.
                                offset: const Offset(0, -42),
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 16, top: 2),
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    // Same adaptive colour as the header row: white
                                    // over artwork, the theme's foreground once the
                                    // admin removes the wallpaper - otherwise the
                                    // pill's white wording would vanish on the pale
                                    // surface.
                                    child: ContentLanguageChip(
                                      color: headerColor,
                                      shadows: headerShadows,
                                    ),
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
                // SECTION ORDER (owner request, 2026-12-09 - it SUPERSEDES the
                // round-5 order, which was Top Trending first):
                //   Newest Arrivals -> Top Trending -> Albums ->
                //   Language Specific Songs -> Recently Played.
                // The carousel and the featured-playlist chips stay attached to
                // the artwork above them, and the listener's own playlists follow
                // the five named sections, so they cannot disturb this order.
                //
                // All three branches below (loaded / loading / empty) build the
                // same sequence on purpose: reordering only the loaded one made the
                // skeleton shelves jump when the catalogue arrived.
                ...switch (sectionsAsync) {
                  AsyncData(value: final sections) => [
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
                        // Show the number the ordering is built on (item 10).
                        playCounts: sections.playCounts,
                        onSeeAll: () {
                          context.navigateTo(
                            HomeSeeAllRoute(
                              kind: HomeSeeAllKind.topTrending,
                            ),
                          );
                        },
                      ),
                      HomeAlbumsSection(albums: sections.albums),
                      HomeLanguageSongsSections(languages: sections.languages),
                    ],
                  AsyncLoading() => [
                      HomeTrackSection(
                        title: context.l10n.newest_arrivals,
                        tracks: const [],
                        isLoading: true,
                      ),
                      HomeTrackSection(
                        title: context.l10n.top_trending,
                        tracks: const [],
                        isLoading: true,
                      ),
                      const HomeAlbumsSection(albums: []),
                      const HomeLanguageSongsSections(languages: []),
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
                      HomeTrackSection(
                        title: context.l10n.newest_arrivals,
                        tracks: const [],
                        isLoading: true,
                      ),
                      HomeTrackSection(
                        title: context.l10n.top_trending,
                        tracks: const [],
                        isLoading: true,
                      ),
                      const HomeAlbumsSection(albums: []),
                      const HomeLanguageSongsSections(languages: []),
                    ],
                },
                // Recently Played closes the five named shelves, and only when
                // there is history to show.
                if (recentlyPlayed.isNotEmpty)
                  const HomeRecentlyPlayedTracksSection(),
                // The listener's own playlists are not one of the five named
                // shelves, so they sit after them rather than splitting the order.
                const HomePlaylistsSection(),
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
        title: const Text('Exit Soulful Bhakti Songs?'),
        content: const Text(
          'Are you sure you want to exit Soulful Bhakti Songs?',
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
/// 96dp tall, which holds the 84dp brand lockup at its real size (the owner
/// asked for ~1.5x the previous 56dp so "Soulful Bhakti Songs" can be read),
/// with contents flush to the leading edge.
///
/// The white "Soulful Bhakti Songs" wordmark that used to sit at the top centre has
/// been removed: the left-hand lockup already carries the name, so the second
/// copy was redundant.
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
      // 96 rather than 80: the brand lockup on the left is now 84dp (1.5x the
      // 56 it used to be, see below), and this row must hold it whole instead of
      // letting a FittedBox shrink it back down. The extra 16dp is compensated
      // for in two places so nothing else moves: `bannerLift` grows by the same
      // 16 (keeps the featured banner at the same Y, and therefore the measured
      // overlap with the wallpaper band) and the content-language pill's translate
      // does too (keeps the pill tucked under the icons).
      height: 96,
      child: Row(
        children: [
          const SizedBox(width: 12),
          // THE BRAND LOCKUP, shown whole - and now the ONLY brand element in
          // this row.
          //
          // This slot used to hold `sangeet-logo.png` — the FULL lockup (SB mark +
          // "Soulful Bhakti Songs" + "Songs") — clipped into a 32dp CIRCLE with
          // BoxFit.cover. A circular crop of a square lockup keeps only its
          // centre, so the name and "Songs" were cut away entirely and what
          // survived was a 32dp smudge. That is exactly what the owner reported:
          // "so tiny that the user can not read the text ... or recognise the
          // icon". No size of a CIRCULAR crop can show that text — the crop was
          // the bug, not just the scale.
          //
          // It is drawn UNCLIPPED (`contain`, so nothing is ever cut) at 56dp
          // where "Soulful Bhakti Songs" renders at ~11dp and "Songs" at ~7dp. The
          // owner asked for ~1.5x so the name is comfortably readable, so it is
          // now 84dp and the lockup's own lettering renders at ~16dp / ~11dp.
          SizedBox(
            width: 84,
            height: 84,
            child: Image.asset(
              'assets/branding/sangeet-logo.png',
              fit: BoxFit.contain,
              // The lockup is downscaled ~6x from its 494px source here; the
              // default low filter visibly softens the lettering at that ratio.
              filterQuality: FilterQuality.medium,
              // Keeps the previous frame while the asset decodes, so the very
              // first frame of a cold start cannot flash an empty slot.
              gaplessPlayback: true,
            ),
          ),
          // The white "Soulful Bhakti Songs" ornate logo that used to fill this slot is
          // GONE, per the owner: the left-hand lockup already carries the name
          // (and now carries it legibly), so a second wordmark in white at the
          // top centre was redundant clutter.
          //
          // A Spacer (not an Expanded wordmark) pushes the two actions to the
          // trailing edge, exactly where they were.
          const Spacer(),
          // Actions: search, then the bell (the account entry point lives in the
          // bottom bar's Profile tab).
          //
          // The pair is nudged up by 8dp (owner's round-5 request: "place the
          // search icon and bell icon on the top right corner ... little bit
          // upper"). The header row grew to 96dp for the larger brand lockup, and
          // centring the two 40dp icon buttons in that row left them visibly low;
          // a Transform moves the paint AND the hit area together, so the tap
          // targets stay exactly under the glyphs - unlike padding/margin hacks,
          // which would move one and not the other.
          Transform.translate(
            offset: const Offset(0, -8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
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
                // Notifications: the OneSignal push + in-app-message inbox, with
                // the unseen count on the bell. Sits right of search.
                NotificationBell(color: color, shadows: shadows),
                const Gap(10),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
