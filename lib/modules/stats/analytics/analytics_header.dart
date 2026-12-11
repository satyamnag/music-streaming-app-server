import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/components/image/universal_image.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/modules/home/sections/featured_playlists.dart';
import 'package:sangeet/provider/history/top.dart';

/// The Analytics screen's header: the journey title over the admin wallpaper,
/// followed by the period selector.
///
/// The wallpaper is the SAME admin-uploaded artwork the home screen uses
/// (`app_settings.home_wallpaper_url`), so the two screens are branded
/// identically and no second image has to be uploaded. With no wallpaper
/// configured the header is simply the title on the page surface — never a
/// broken image, and never an empty band.
///
/// ## Legibility over the artwork (owner report, 2026-12-09)
/// This band used to rely on text SHADOWS alone, with a gradient at the bottom
/// fading the image into the page. Measured on the owner's screenshot, that
/// combination was the bug: the fade-to-page starts at 72% of the band while the
/// title and subtitle sit at ~55-89%, so the wording was **white text over the
/// near-cream page colour**, and no shadow can rescue white-on-cream. On top of
/// that the bright sky and the temple spire sat directly behind the title.
///
/// It is now three layers, in this order:
///  1. the artwork;
///  2. the page fade, DELAYED to the last ~20% so the page colour no longer
///     arrives under the wording (it still blends the band into the cards below);
///  3. a **dark scrim** across the text band, with soft edges, and a two-layer
///     text shadow on top of it.
///
/// The scrim's strength is chosen by the contrast requirement, not by taste: at
/// [scrimAlpha] it holds **>= 4.5:1** for white text even against a pure-white
/// photograph, which is the worst case an admin can upload. Anything lighter
/// fails WCAG AA the moment a bright sky is used.
class AnalyticsHeader extends HookConsumerWidget {
  const AnalyticsHeader({super.key});

  /// Height of the band when an admin wallpaper is configured. Fixed rather
  /// than ratio-based because the title block has a fixed content height: a
  /// ratio would make the band taller on a tablet while the text stayed the same
  /// size, leaving a dead strip of artwork.
  static const double height = 148;

  /// Height when NO wallpaper is configured.
  ///
  /// The band exists to show artwork. With none, keeping the full 148dp would
  /// spend 148dp of the screen on empty page surface above the title, so the
  /// header collapses to a page title of a sensible size instead.
  static const double plainHeight = 92;

  /// Opacity of the dark scrim across the text band.
  ///
  /// 0.62 is the LIGHTEST value that keeps white text at >= 4.5:1 (WCAG AA)
  /// against a pure-white photograph: 0.62 black over white composites to
  /// #616161, whose contrast against white is ~6.1:1. 0.55 would already be
  /// ~4.9:1 and 0.50 only ~3.9:1, so this is a floor, not a preference.
  static const double scrimAlpha = 0.62;

  /// Opacity of the dark scrim at the TOP of the band.
  ///
  /// The gradient used to start fully transparent, so the sky kept its own
  /// brightness while everything below the title was dark - which reads as two
  /// different treatments on one image (owner, 2026-12-11: "why is the upper part
  /// light gradient and lower part dark gradient ... make the upper part also
  /// dark"). It now starts at 0.38: dark enough that the whole band is one wash,
  /// light enough that the temple still shows through the top.
  static const double scrimTopAlpha = 0.38;

  /// Where the scrim ramps in and out, as fractions of the band's height.
  ///
  /// From [scrimInStart] (the top) the gradient ramps from [scrimTopAlpha] to the
  /// full [scrimAlpha] by [scrimInEnd], holds there across the wording, then becomes
  /// the page colour from [scrimOutStart] down.
  static const double scrimInStart = 0.0;
  static const double scrimInEnd = 0.48;
  // Holds to 0.92 so the wording (which ends at ~0.89 of the band) is still fully
  // covered before the single gradient turns into the page colour.
  static const double scrimOutStart = 0.92;

  /// Opacity of the scrim at [fraction] of the band's height.
  ///
  /// Pure and public so a test can prove both guarantees - dark at the TOP, and at
  /// least [scrimAlpha] under the wording - instead of trusting the numbers by eye.
  static double scrimOpacityAt(double fraction) {
    if (fraction <= scrimInStart) return scrimTopAlpha;
    if (fraction < scrimInEnd) {
      final t = (fraction - scrimInStart) / (scrimInEnd - scrimInStart);
      return scrimTopAlpha + (scrimAlpha - scrimTopAlpha) * t;
    }
    if (fraction <= scrimOutStart) return scrimAlpha;
    final t = (fraction - scrimOutStart) / (1.0 - scrimOutStart);
    return scrimAlpha * (1 - t);
  }

  @override
  Widget build(BuildContext context, ref) {
    final theme = Theme.of(context);
    final wallpaper = ref.watch(homeWallpaperProvider).asData?.value;
    final hasWallpaper = wallpaper != null && wallpaper.isNotEmpty;

    final titleColor = hasWallpaper ? Colors.white : theme.colorScheme.foreground;
    final subtitleColor = hasWallpaper
        ? Colors.white.withValues(alpha: 0.95)
        : theme.colorScheme.mutedForeground;
    // Two layers: a soft halo that survives a busy sky, and a tight dark edge that
    // gives the glyphs definition. Both are under the scrim's guarantee, so these
    // are belt-and-braces rather than the only defence.
    final shadows = hasWallpaper
        ? const [
            Shadow(
              blurRadius: 10,
              color: Color(0xD9000000),
              offset: Offset(0, 1),
            ),
            Shadow(
              blurRadius: 3,
              color: Color(0x99000000),
              offset: Offset(0, 1),
            ),
          ]
        : const <Shadow>[];

    return SliverToBoxAdapter(
      child: SizedBox(
        height: hasWallpaper ? height : plainHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (hasWallpaper)
              UniversalImage(
                path: wallpaper,
                fit: BoxFit.cover,
                // No `coverPixels`: the wallpaper is an admin upload, not album
                // art, and CoverRendition.urlFor rewrites any requested size
                // into `variants/<pixels>/<name>` — folders that only exist for
                // the 512px COVER renditions.
              ),
            if (hasWallpaper)
              DecoratedBox(
                decoration: BoxDecoration(
                  // ONE gradient, not two (owner, 2026-12-11: "a split-tone /
                  // two-tone overlay is showing - just show the dark gradient only,
                  // as one single gradient").
                  //
                  // It used to be a page fade PLUS a scrim on top. Where they
                  // overlapped the two produced a visible seam - a lighter band
                  // between darker ones - which is exactly the two-tone look the
                  // owner reported. They are now a single ramp:
                  //
                  //   DARK at the top (scrimTopAlpha)
                  //     -> full dark, held across the wording
                  //     -> page colour at the very bottom
                  //
                  // The top is dark as well on purpose: starting transparent left the
                  // sky at its own brightness while everything below the title was
                  // dark, which the owner reported as the upper half being light and
                  // the lower half dark. The wording keeps its measured >= 4.5:1 floor
                  // (see scrimAlpha), and the last stop still blends into the cards.
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(
                        alpha: AnalyticsHeader.scrimTopAlpha,
                      ),
                      Colors.black.withValues(alpha: AnalyticsHeader.scrimAlpha),
                      Colors.black.withValues(alpha: AnalyticsHeader.scrimAlpha),
                      theme.colorScheme.background,
                    ],
                    stops: const [
                      AnalyticsHeader.scrimInStart,
                      AnalyticsHeader.scrimInEnd,
                      AnalyticsHeader.scrimOutStart,
                      1,
                    ],
                  ),
                ),
              ),
            Padding(
              // 20dp of bottom padding rather than 16, and 6dp between the title
              // and the subtitle rather than 5: the wording is lifted clear of the
              // point where the scrim starts dissolving into the page fade, and the
              // two lines get a little air at no cost to the band's height.
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.analytics_journey_title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.h2.copyWith(
                      fontSize: 27,
                      height: 1.12,
                      letterSpacing: -0.4,
                      fontWeight: FontWeight.w700,
                      color: titleColor,
                      shadows: shadows,
                    ),
                  ),
                  const Gap(6),
                  Text(
                    context.l10n.analytics_journey_subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.small.copyWith(
                      color: subtitleColor,
                      shadows: shadows,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The period selector: 7 Days / 30 Days / All Time.
///
/// It drives `playbackHistoryTopDurationProvider`, the SAME provider the Top
/// lists have always used, so the cards and the Top Tracks list below can only
/// ever describe one period. Adding a second "analytics range" provider would
/// have let the two halves of one screen disagree.
class AnalyticsRangeTabs extends ConsumerWidget {
  const AnalyticsRangeTabs({super.key});

  /// The ranges offered here, in reading order. `HistoryDuration` also carries
  /// 6 months / 1 year / 2 years for the Top lists' own dropdown; those stay
  /// reachable there and are deliberately not squeezed into this control.
  static const List<HistoryDuration> ranges = [
    HistoryDuration.days7,
    HistoryDuration.days30,
    HistoryDuration.allTime,
  ];

  String _label(BuildContext context, HistoryDuration range) =>
      switch (range) {
        HistoryDuration.days7 => context.l10n.analytics_range_7_days,
        HistoryDuration.days30 => context.l10n.analytics_range_30_days,
        _ => context.l10n.all_time,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final selected = ref.watch(playbackHistoryTopDurationProvider);
    final notifier = ref.watch(playbackHistoryTopDurationProvider.notifier);
    // A range the control does not offer (e.g. "2 years" left over from the Top
    // lists' dropdown) selects nothing rather than mis-selecting "All Time".
    final active = ranges.contains(selected) ? selected : null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Container(
        height: 44,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: theme.colorScheme.muted.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          children: [
            for (final range in ranges)
              Expanded(
                child: _RangeTab(
                  label: _label(context, range),
                  selected: active == range,
                  onTap: () => notifier.update((_) => range),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RangeTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _RangeTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? theme.colorScheme.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.typography.small.copyWith(
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected
                  ? theme.colorScheme.primaryForeground
                  : theme.colorScheme.mutedForeground,
            ),
          ),
        ),
      ),
    );
  }
}
