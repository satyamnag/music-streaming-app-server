import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'package:sangeet/collections/routes.gr.dart';
import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/components/badges/new_badge.dart';
import 'package:sangeet/components/branding/brand_wordmark.dart';
import 'package:sangeet/components/image/universal_image.dart';
import 'package:sangeet/components/track_card/card_colors.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/modules/home/sections/specials.dart';
import 'package:sangeet/modules/monetization/premium_access.dart';
import 'package:sangeet/provider/audio_player/audio_player.dart';
import 'package:sangeet/provider/new_arrivals/new_arrivals.dart';

/// Full-width "Featured Playlist" carousel shown above the Albums shelf on the
/// home screen. Each slide is a curated shelf (e.g. "Ganesha Special") rendered
/// as a banner carrying a "FEATURED PLAYLIST" eyebrow, the title, its song count
/// and a "Play Now" button that starts the whole queue — all of it set on the
/// RIGHT of the artwork.
///
/// This is a plain BOX widget, not a sliver: the home screen lays it inside the
/// wallpaper's stack so the carousel sits ON the artwork, and it paints no
/// background of its own so the wallpaper shows around the banner.
///
/// Layout notes:
///  - One slide fills the carousel exactly ([slideWidthFraction] is 1). It used
///    to be 0.92 so the neighbouring slide peeked in at the screen edges to
///    signal that the row scrolls — which instead meant a swipe brought artwork
///    in from OUTSIDE the carousel. The gutter is now applied OUTSIDE the pager
///    (see [slideMargin]) and the pager is clipped to the inset box, so the
///    banner slides within the carousel and nothing enters from beyond it.
///  - The list uses a [PageView], which clips its viewport and snaps to a slide,
///    rather than a free-scrolling ListView that would neither snap nor report
///    its page.
///  - The page dots are painted INSIDE each slide's artwork, at its bottom
///    centre, and only when there is more than one slide.
///  - Nothing darkens the artwork. The banner is shown at full brightness and
///    the white copy carries its own text shadows, so an uploaded banner looks
///    exactly as the admin exported it.
class HomeSpecialsCarousel extends HookConsumerWidget {
  /// Fraction of the viewport one slide occupies.
  ///
  /// A full 1.0 deliberately: at 0.92 the next and previous banners were visible
  /// at the left and right edges of the screen, which reads as the carousel
  /// leaking outside itself. At 1.0 exactly one banner occupies the carousel and
  /// [slideMargin] provides the gutter.
  static const double slideWidthFraction = 1;

  /// Horizontal margin around a slide, at scale == 1.
  ///
  /// This is what separates the banner from the carousel's edge now that a slide
  /// fills the viewport. 12 matches the gutter the design shows on a 360dp
  /// phone.
  ///
  /// Applied as padding AROUND the pager, not inside each page: padding inside a
  /// page leaves the page's own edge flush with the carousel's edge, so during a
  /// swipe the incoming banner is clipped at the carousel edge and reads as
  /// sliding in from beside the app. Padding outside insets the clip itself, so
  /// a slide can only ever be seen inside the box the resting banner occupies.
  static const double slideMargin = 12;

  /// Corner radius of a slide, and of the carousel's own clip.
  ///
  /// ONE constant for both, deliberately. Every slide rounds its corners with
  /// this radius, and the pager is clipped with the same value, so the two curves
  /// coincide and a corner reads as curved at every point of a swipe. If the clip
  /// were the plain `ClipRect` this replaced, its right angles would cut across
  /// the slide's rounded corner mid-slide, which is exactly the "the corners are
  /// right angled while sliding" defect.
  ///
  /// Keeping it shared is what stops the two drifting apart later: a clip rounder
  /// than the slide would reveal background through the slide's own square
  /// corner, and a squarer clip would bring the right angle back.
  static const double slideRadius = 14;

  /// Aspect ratio of an admin-uploaded landscape banner: 8:3 (2.667:1).
  ///
  /// This is enforced on upload (WebP only, 8:3), so the slide can size itself
  /// from the artwork's own ratio and never letterbox or stretch a banner.
  static const double bannerAspectRatio = 8 / 3;

  /// Aspect ratio of a slide that has NO admin banner and falls back to its
  /// track artwork. Taller than the 8:3 banner because the copy block (eyebrow
  /// + title + count + button) needs room beside a square cover.
  static const double fallbackAspectRatio = 16 / 9;

  /// Slide height when the shelf has NO banner: sized to hold the square
  /// artwork band plus the title/subtitle/button.
  static const double slideHeight = 190;

  const HomeSpecialsCarousel({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final theme = Theme.of(context);
    final scale = theme.scaling;
    final specials = ref.watch(homeSpecialsProvider);
    final controller = usePageController(viewportFraction: slideWidthFraction);
    final page = useState(0);

    // Nothing to show until the catalogue resolves, or when no shelf matched.
    // A zero-size box, not a sliver: this widget is laid inside the home
    // screen's wallpaper stack.
    if (specials.isEmpty) return const SizedBox.shrink();

    // One dot row, shared by the whole carousel.
    //
    // Owner follow-up (2026-12-09): the dots used to be handed to EACH slide and
    // painted inside it, so they travelled with the banner during a swipe. Only the
    // banner should move; the dots must stay put and change only their active
    // state. They are therefore rendered ONCE, outside the PageView, in the band
    // under it (see the Column below) - a slide no longer receives them at all.
    final dots = specials.length > 1
        ? _PageDots(
            count: specials.length,
            active: page.value,
            // Tapping a dot pages the carousel to that slide. The dots were
            // previously inert (a plain AnimatedContainer with no gesture),
            // so they looked like navigation but did nothing.
            onSelect: (index) {
              if (!controller.hasClients) return;
              controller.animateToPage(
                index,
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
              );
              page.value = index;
            },
          )
        : null;

    return Padding(
      // Bottom padding removed (owner, 2026-12-09): the dots band already closes
      // the carousel, and the extra space under it widened the gap to the deity
      // chips below for no reason.
      padding: EdgeInsets.only(top: 4 * scale),
      // The row is tall enough for the tallest slide shape: a banner is 8:3
      // (short), while a shelf without a banner falls back to the square-art
      // layout (taller). Each slide centres itself in the row, so a banner is
      // never stretched to fill someone else's height.
      child: SizedBox(
        height: slideHeight * scale,
        // ---------------------------------------------------------------------
        // The carousel CLIPS to its own bounds, and the gutter lives OUTSIDE
        // the pager rather than inside each page.
        //
        // WHY, because the previous arrangement looked correct and was not:
        // the margin used to be the padding of each PAGE, so a page filled the
        // viewport and its 12dp gutter sat INSIDE the pager's own rect. During a
        // swipe the incoming page's left edge therefore landed exactly on the
        // carousel's right edge, and what the reader saw was the next banner
        // appearing at the extreme right of the PHONE and sliding in — the page
        // was clipped at the screen edge, so it read as arriving from outside the
        // app rather than as a card moving within its own row. Measured on a
        // 360dp viewport: mid-swipe the incoming page's rect was L=502..R=838
        // against a carousel at 220..580, i.e. 258dp of it painted beyond the
        // carousel's right edge before any clip was applied.
        //
        // Moving the margin to `Padding` around the pager insets the CLIP itself,
        // so the visible area of the carousel is the visible area of a slide:
        // nothing a slide paints can appear anywhere the resting banner does not
        // already occupy. `ClipRect` then makes that guarantee structural - the
        // pager can no longer paint a single pixel outside the box it was given,
        // whatever the page transformer does.
        //
        // The gutter stays identical to before (12dp each side), and the resting
        // banner keeps exactly the size and position it had, so nothing about the
        // settled layout changes - only what is visible mid-swipe.
        // ---------------------------------------------------------------------
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: slideMargin * scale),
          // ClipRRect with the SAME radius a slide rounds its own corners with
          // ([slideRadius]), not a plain ClipRect.
          //
          // WHY: every slide draws its corners with `BorderRadius.circular(14)`.
          // A `ClipRect` cuts the carousel with RIGHT ANGLES, so while a slide is
          // moving, its rounded corner is intersected with a square edge and the
          // visible corner is square - the banner's own curves disappear exactly
          // during the slide, which is when they are most noticeable. At rest the
          // slide is fully inside the clip and its own radius shows, so the
          // defect is only visible mid-swipe. Matching the clip's radius to the
          // slide's makes the two curves coincide, so the corner reads as curved
          // at every point of the animation.
          //
          // The radius is a shared constant so the clip and the slides cannot
          // drift apart: a clip rounder than the slide would show background
          // through the slide's square corner, and a squarer clip reintroduces
          // the right angle this replaces.
          child: ClipRRect(
            borderRadius: BorderRadius.circular(slideRadius * scale),
            child: PageView.builder(
              controller: controller,
              itemCount: specials.length,
              onPageChanged: (index) => page.value = index,
              itemBuilder: (context, index) {
                final special = specials[index];
                return _SpecialSlide(
                  key: ValueKey(special.id),
                  special: special,
                  // A shelf published within the last 48 hours carries the NEW
                  // pennant (owner, 2026-12-09).
                  isNew:
                      ref.watch(newArrivalsValueProvider).isNewSpecial(special.id),
                  onPlay: () async {
                    // Listening requires a signed-in user for EVERY track, free
                    // or paid, so ask before either starting a queue or opening
                    // the shelf screen — otherwise the screen opens onto a queue
                    // that cannot play.
                    //
                    // For a signed-IN listener this returns immediately (it is a
                    // synchronous state read, no dialog, no network), so it does
                    // not stand between the tap and the screen.
                    if (!await PremiumAccess.requireSignInToPlay(
                      context,
                      ref,
                    )) {
                      return;
                    }

                    // The sign-in dialog is an await, so the shelf may be gone
                    // by now.
                    if (!context.mounted) return;

                    // BOTH, IN THE SAME FRAME.
                    //
                    // This used to `await load(...)` BEFORE navigating, so the
                    // screen could not appear until the queue had finished
                    // fetching - a network round trip between the tap and the
                    // destination. Now the queue is started (not awaited) and the
                    // screen opens immediately; the destination renders from the
                    // same `audioPlayerProvider`, so the two still cannot
                    // disagree about what is playing.
                    //
                    // `special.tracks` is already in the admin's order: the
                    // explicit `trackIds` first, in their stored `position`
                    // sequence, followed by any keyword matches (see
                    // `_buildSpecials`). `initialIndex: 0` therefore starts at
                    // the first track.
                    final starting = ref
                        .read(audioPlayerProvider.notifier)
                        .load(special.tracks, initialIndex: 0, autoPlay: true);

                    // Same destination the Featured Playlist chips open, reached
                    // only when the artist has not already been disposed
                    // mid-await.
                    context.navigateTo(FeaturedPlaylistRoute(id: special.id));

                    // Playback failures are the player's own UI; nothing here may
                    // delay or cancel the screen the listener just opened.
                    unawaited(starting);
                  },
                );
              },
            ),
          ),
              ),
            ),
            // The dot row, OUTSIDE the pager: it does not move with a slide, only
            // its active dot changes. It sits in the band under the banner, inside
            // the carousel's existing height, so nothing below shifts.
            if (dots != null) dots,
          ],
        ),
      ),
    );
  }
}

/// One carousel slide: artwork on the left, title/subtitle and the
/// "Play Now" button on the right.
class _SpecialSlide extends StatelessWidget {
  final HomeSpecial special;
  final VoidCallback onPlay;

  /// Whether this shelf was published within the last 48 hours, which draws the
  /// NEW pennant on the artwork.
  final bool isNew;

  const _SpecialSlide({
    super.key,
    required this.special,
    required this.onPlay,
    this.isNew = false,
  });

  @override
  Widget build(BuildContext context) {
    // Prefer the shelf cover; otherwise use the first track's artwork.
    final cover = special.imageUrl.isNotEmpty
        ? special.imageUrl
        : special.tracks.first.album.images
            .smallest(ImagePlaceholder.albumArt);

    // A slide is ONLY the artwork now.
    //
    // The page dots used to be wrapped around it here, which made them a child of
    // the PageView's item and therefore something that slid with the banner. They
    // belong to the carousel, not to a slide, so they are rendered once in
    // `HomeSpecialsCarousel.build`, outside the pager.
    if (special.hasBanner) {
      return Center(
        child: AspectRatio(
          aspectRatio: HomeSpecialsCarousel.bannerAspectRatio,
          child: _BannerSlide(
            special: special,
            cover: cover,
            onPlay: onPlay,
            isNew: isNew,
          ),
        ),
      );
    }

    return _SquareSlide(
      special: special,
      cover: cover,
      onPlay: onPlay,
      isNew: isNew,
    );
  }
}

/// A slide backed by an admin-uploaded landscape banner (8:3 WebP).
///
/// The artwork fills the slide and the copy sits on the RIGHT of it: the
/// eyebrow ("FEATURED PLAYLIST"), the playlist name, its song count and the
/// "Play Now" button, right-aligned as one block.
///
/// There is deliberately NO scrim over the artwork. A left-to-right black
/// gradient (up to 90% opacity) used to darken the copy's half of the banner,
/// which read as an ugly wash across the admin's artwork — the banner is now
/// shown at full brightness and legibility is carried by the text's own shadows,
/// which cost the image nothing. The page dots sit inside the banner at its
/// bottom centre.
class _BannerSlide extends StatelessWidget {
  final HomeSpecial special;
  final String cover;
  final VoidCallback onPlay;
  final bool isNew;

  const _BannerSlide({
    required this.special,
    required this.cover,
    required this.onPlay,
    this.isNew = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scale = theme.scaling;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(HomeSpecialsCarousel.slideRadius * scale),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          UniversalImage(path: cover, fit: BoxFit.cover),
          // NEW pennant, top-left of the artwork: the copy block owns the right
          // side of the banner, so the opposite corner is the only free one.
          if (isNew)
            Positioned(
              left: 8 * scale,
              top: 8 * scale,
              child: NewBadge(width: 40 * scale),
            ),
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 14 * scale,
              vertical: 10 * scale,
            ),
            child: Align(
              alignment: Alignment.centerRight,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _FeaturedEyebrow(scale: scale),
                  Gap(4 * scale),
                  Text(
                    // The shelf titles already end in "Special"; the design shows
                    // a bare playlist name, so the suffix is dropped for display.
                    _displayTitle(special.title),
                    textAlign: TextAlign.right,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.h3.copyWith(
                      fontWeight: FontWeight.w700,
                      // The owner's reference is dark maroon wording on the
                      // (yellowish) admin banner, not white-on-shadow. A banner
                      // uploaded with a dark palette would read worse this way; that
                      // is the owner's chosen design, recorded in
                      // docs/HOME-CAROUSEL.md.
                      color: theme.colorScheme.primary,
                      height: 1.05,
                      // A CREAM HALO so the maroon title stays legible on ANY uploaded
                      // banner (owner request, 2026-12-12: "put shadow for title text of
                      // each banner so that it can easily be visible even on the banner
                      // image"). Two shadows: a tight one that hugs each glyph and traces
                      // its outline, and a soft wide one that lifts the whole word off a
                      // busy photograph. Both are the banner's own cream, so the treatment
                      // reads as part of the artwork rather than a grey drop shadow - and
                      // because it is a shadow, the text colour and weight are unchanged.
                      shadows: const [
                        Shadow(
                          color: Color(0xE6F7EEDC),
                          blurRadius: 3,
                          offset: Offset(0, 0),
                        ),
                        Shadow(
                          color: Color(0xB3F7EEDC),
                          blurRadius: 10,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                  Gap(2 * scale),
                  Text(
                    context.l10n.songs_count(special.tracks.length),
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.xSmall.copyWith(
                      color: theme.colorScheme.primary.withValues(alpha: 0.85),
                    ),
                  ),
                  Gap(8 * scale),
                  _PlayNowButton(onPlay: onPlay),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Strips a trailing " Special" from a shelf title for the banner headline.
///
/// The curated shelves are named "Ganesha Special", "Rama Special", ... which
/// is correct in the admin panel but reads as a label rather than a playlist
/// name on the banner. An admin-set title without the suffix is left untouched.
String _displayTitle(String title) {
  final trimmed = title.trim();
  const suffix = ' special';
  if (trimmed.toLowerCase().endsWith(suffix)) {
    final stripped = trimmed.substring(0, trimmed.length - suffix.length).trim();
    if (stripped.isNotEmpty) return stripped;
  }
  return trimmed;
}

/// The small uppercase "FEATURED PLAYLIST" label above a banner's title.
///
/// Owner reference (2026-12-09): the eyebrow is a MAROON PILL with white
/// uppercase letter-spaced text, not bare white wording on the artwork.
class _FeaturedEyebrow extends StatelessWidget {
  final double scale;

  const _FeaturedEyebrow({required this.scale});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // FittedBox so the label shrinks to fit a narrow slide instead of
    // truncating to "FEATURED PL…" (which is what a fixed size did on a
    // 360dp phone, where the slide is ~330dp and the copy column ~200dp).
    // Aligned right because the whole copy block sits on the banner's right.
    return Align(
      alignment: Alignment.centerRight,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: 9 * scale,
            vertical: 3 * scale,
          ),
          decoration: BoxDecoration(
            color: theme.colorScheme.primary,
            borderRadius: BorderRadius.circular(5 * scale),
          ),
          child: Text(
            context.l10n.featured_playlist.toUpperCase(),
            maxLines: 1,
            style: theme.typography.xSmall.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: theme.colorScheme.primaryForeground,
            ),
          ),
        ),
      ),
    );
  }
}

/// The "Play Now" pill, shared by both slide layouts.
///
/// Owner reference (2026-12-09): a maroon pill with a GOLD outline, the play
/// triangle and the wording in the instance's on-primary colour.
class _PlayNowButton extends StatelessWidget {
  final VoidCallback onPlay;

  const _PlayNowButton({required this.onPlay});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scale = theme.scaling;

    return GestureDetector(
      onTap: onPlay,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 14 * scale,
          vertical: 7 * scale,
        ),
        decoration: BoxDecoration(
          color: theme.colorScheme.primary,
          borderRadius: BorderRadius.circular(20 * scale),
          border: Border.all(
            color: BrandWordmark.goldLight,
            width: 1.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              SangeetIcons.play,
              size: 14 * scale,
              color: theme.colorScheme.primaryForeground,
            ),
            Gap(6 * scale),
            Text(
              context.l10n.play_now,
              style: theme.typography.small.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.primaryForeground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The fallback slide for a shelf with no banner: square track art on the left,
/// title/subtitle/button on the right.
///
/// The page dots ride inside the square artwork so they stay within the card,
/// matching where they sit on a banner slide, instead of hanging in a band
/// underneath the carousel.
class _SquareSlide extends StatelessWidget {
  final HomeSpecial special;
  final String cover;
  final VoidCallback onPlay;
  final bool isNew;

  const _SquareSlide({
    required this.special,
    required this.cover,
    required this.onPlay,
    this.isNew = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scale = theme.scaling;

    // The slide takes the first track's admin-configured colors, so a special
    // matches how its tracks look elsewhere in the app.
    final first = special.tracks.first;
    final configuredBg = first is SangeetFullTrackObject ? first.cardBgColor : null;
    final configuredText =
        first is SangeetFullTrackObject ? first.cardTextColor : null;
    final bg = cardBackgroundColor(configuredBg, theme.colorScheme.card);
    final titleColor = parseCardColor(configuredText) ??
        (configuredBg != null
            ? readableTextOn(bg)
            : theme.colorScheme.foreground);
    final subtitleColor = parseCardColor(configuredText) ??
        (configuredBg != null
            ? readableTextOn(bg).withValues(alpha: 0.75)
            : theme.colorScheme.mutedForeground);

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(HomeSpecialsCarousel.slideRadius * scale),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Square-ish artwork band on the left. The page dots are no longer
          // painted inside it (owner reference, 2026-12-09): they sit in their own
          // band below the slide, so they cannot overlap the copy or the button.
          SizedBox(
            width: HomeSpecialsCarousel.slideHeight * scale,
            child: Stack(
              fit: StackFit.expand,
              children: [
                UniversalImage(path: cover, fit: BoxFit.cover),
                if (isNew)
                  Positioned(
                    left: 8 * scale,
                    top: 8 * scale,
                    child: NewBadge(width: 36 * scale),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                12 * scale,
                12 * scale,
                12 * scale,
                12 * scale,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        context.l10n.featured_playlist.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.typography.xSmall.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.4,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      Gap(2 * scale),
                      Text(
                        _displayTitle(special.title),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.typography.base.copyWith(
                          fontWeight: FontWeight.w700,
                          color: titleColor,
                        ),
                      ),
                      Gap(2 * scale),
                      Text(
                        context.l10n.songs_count(special.tracks.length),
                        maxLines: 1,
                        style: theme.typography.xSmall.copyWith(
                          color: subtitleColor,
                        ),
                      ),
                    ],
                  ),
                  // "Play Now" starts the whole shelf as the play queue.
                  _PlayNowButton(onPlay: onPlay),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Small dot indicator showing which slide is active, in its own band BELOW the
/// slide.
///
/// ## Position (owner reference, 2026-12-09)
/// These used to be painted inside each slide's artwork at its bottom centre. On
/// a real phone that put them on top of the "Play Now" button's lower half, so a
/// tap in the shared band paged the carousel instead of playing. They now occupy
/// a band under the slide, inside the carousel's existing height, so nothing
/// below the carousel moves.
///
/// ## Styling (same reference)
/// The active dot is the theme's primary (deep maroon) and the others are the
/// theme's accent (gold) softened towards the page, which is the maroon-plus-beige
/// pair the reference shows. They are drawn on the page rather than on artwork, so
/// the soft black shadow the old white dots needed is gone.
///
/// Each dot is still a real control: tapping it pages the carousel to that slide.
/// The dot stays visually tiny but sits in a 22x22 (scaled) tap target, which is
/// the ergonomic compromise between the reference's tight spacing and a
/// comfortably tappable marker on a 320dpi phone.
class _PageDots extends StatelessWidget {
  /// Side of the square tap target around each dot, at scale == 1.
  static const double tapTarget = 22;

  final int count;
  final int active;
  final ValueChanged<int> onSelect;

  const _PageDots({
    required this.count,
    required this.active,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scale = theme.scaling;

    return SizedBox(
      height: tapTarget * scale,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: List.generate(count, (index) {
          final isActive = index == active;
          return Semantics(
            button: true,
            selected: isActive,
            label: 'Show slide ${index + 1} of $count',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelect(index),
              child: SizedBox(
                height: tapTarget * scale,
                width: tapTarget * scale,
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    height: 7 * scale,
                    width: 7 * scale,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isActive
                          ? theme.colorScheme.primary
                          : theme.colorScheme.accent.withValues(alpha: 0.55),
                    ),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}
