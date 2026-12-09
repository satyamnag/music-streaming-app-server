import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/components/track_card/track_card.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/modules/home/sections/home_section_layout.dart';
import 'package:sangeet/modules/monetization/premium_access.dart';
import 'package:sangeet/provider/new_arrivals/new_arrivals.dart';

/// The home screen's track card, shared.
///
/// Resolves the track's own premium lock state and admin-configured card colors
/// and gates the tap through [PremiumAccess], then renders the common
/// [TrackCard] anatomy. Every surface that shows a track card (the home rows,
/// search, analytics) renders this widget, so the cover, corner radius,
/// typography and internal gaps can only be defined once.
class HomeTrackCard extends HookConsumerWidget {
  final SangeetTrackObject track;
  final String imageUrl;
  final VoidCallback onTap;

  /// What the card's play control does. Null (the default) renders no control.
  /// It runs through the same premium gate as [onTap], so a locked track can
  /// never be played by tapping the circle instead of the card.
  final VoidCallback? onPlay;

  /// Card width. Defaults to the home rows' fixed [HomeSectionLayout.cardWidth]
  /// box, which is also the cover's width; a grid passes its own tile width.
  final double? width;

  /// Optional label painted on the cover, e.g. "1.2K plays" on Top Trending.
  /// Null (the default) keeps every other shelf pixel-identical to before.
  final String? badgeText;

  const HomeTrackCard({
    super.key,
    required this.track,
    required this.imageUrl,
    required this.onTap,
    this.onPlay,
    this.width,
    this.badgeText,
  });

  @override
  Widget build(BuildContext context, ref) {
    final scale = Theme.of(context).scaling;
    final locked = PremiumAccess.isTrackLocked(track, ref);

    // Admin-configured card colors (null = keep the theme defaults). Bind to a
    // local first: Dart cannot type-promote a `final` field.
    final currentTrack = track;
    final String? configured = currentTrack is SangeetFullTrackObject
        ? currentTrack.cardBgColor
        : null;
    final String? configuredText = currentTrack is SangeetFullTrackObject
        ? currentTrack.cardTextColor
        : null;

    // Both of the card's tap targets play the track, so both have to clear the
    // gate first. One gate for the two of them keeps them from drifting.
    //
    // The gate runs for EVERY track, not only locked ones. `gateTrackPlay`
    // already requires a signed-in user before anything else (any track, free or
    // paid) and only then decides whether the paywall is needed, so gating on
    // `locked` alone left the largest hole in the rule: a signed-out tap on a
    // FREE track skipped the sign-in prompt and the player refused silently, so
    // the button appeared dead. `locked` now only decides the crown badge.
    VoidCallback? gated(VoidCallback? action) {
      if (action == null) return null;
      return () async {
        await PremiumAccess.gateTrackPlay(
          context: context,
          ref: ref,
          track: track,
          feature: () async => action(),
        );
      };
    }

    return TrackCard(
      width: width ?? HomeSectionLayout.cardWidth * scale,
      imageUrl: imageUrl,
      title: track.name,
      // No album line, and room for the name in full: a track card shows only
      // the track's own name, on up to two lines. The album it belongs to is
      // still one tap away on the card, and repeating it here cost the name the
      // width it needed — with the album line gone the name fits in one line
      // when it can and wraps to two when it must, and because the card always
      // reserves two lines every track card is exactly the same height either
      // way. See TrackCard.titleLines and HomeSectionLayout.twoLineTrackCardHeight.
      titleLines: 2,
      locked: locked,
      cardBgColor: configured,
      cardTextColor: configuredText,
      badgeText: badgeText,
      // NEW for anything published within the last 48 hours (owner, 2026-12-09).
      // Read HERE rather than passed in from every shelf: one place, so every
      // surface that shows a track card gets the badge and none can forget it.
      isNew: ref.watch(newArrivalsValueProvider).isNewTrack(track.id),
      onTap: gated(onTap)!,
      onPlay: gated(onPlay),
      // No offline control on the cover. Downloading is offered on the
      // full-screen player only (owner request, 2026-12-05): see the comment in
      // TrackCard where the control used to sit.
    );
  }
}
