import 'package:auto_route/auto_route.dart';
import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sliding_up_panel/sliding_up_panel.dart';

import 'package:sangeet/collections/assets.gen.dart';
import 'package:sangeet/collections/routes.gr.dart';
import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/components/framework/app_pop_scope.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/modules/player/player_actions.dart';
import 'package:sangeet/modules/player/player_circle_shell.dart';
import 'package:sangeet/modules/player/player_ui_metrics.dart';
import 'package:sangeet/modules/player/wallpaper_action_button.dart';
import 'package:sangeet/modules/player/ringtone_action_button.dart';
import 'package:sangeet/modules/player/player_controls.dart';
import 'package:sangeet/modules/player/volume_slider.dart';
import 'package:sangeet/components/dialogs/track_details_dialog.dart';
import 'package:sangeet/components/titlebar/titlebar.dart';
import 'package:sangeet/components/image/universal_image.dart';
import 'package:sangeet/extensions/constrains.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/modules/root/spotube_navigation_bar.dart';
import 'package:sangeet/provider/audio_player/audio_player.dart';
import 'package:sangeet/services/audio_player/audio_player.dart';
import 'package:sangeet/provider/server/active_track_sources.dart';
import 'package:sangeet/provider/volume_provider.dart';
import 'package:sangeet/services/images/cover_renditions.dart';

class PlayerView extends HookConsumerWidget {
  final PanelController panelController;
  final ScrollController scrollController;
  const PlayerView({
    super.key,
    required this.panelController,
    required this.scrollController,
  });

  @override
  Widget build(BuildContext context, ref) {
    final sourcedCurrentTrack = ref.watch(activeTrackSourcesProvider);
    final currentActiveTrack =
        ref.watch(audioPlayerProvider.select((s) => s.activeTrack));
    final currentActiveTrackSource = sourcedCurrentTrack.asData?.value?.source;
    final isLocalTrack = currentActiveTrack is SangeetLocalTrackObject;
    // The Original/Karaoke toggle is only meaningful when the track actually
    // ships a karaoke variant; otherwise the whole row is inert.
    final karaokeAvailable = currentActiveTrack is SangeetFullTrackObject &&
        (currentActiveTrack.karaokeStoragePath?.trim().isNotEmpty ?? false);
    final mediaQuery = MediaQuery.sizeOf(context);

    final shouldHide = useState(true);

    ref.listen(navigationPanelHeight, (_, height) {
      shouldHide.value = height.ceil() == kNavigationBarHeight;
    });

    if (shouldHide.value) {
      return const SizedBox();
    }

    useEffect(() {
      if (mediaQuery.lgAndUp) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          panelController.close();
        });
      }
      return null;
    }, [mediaQuery.lgAndUp]);

    String albumArt = useMemoized(
      () => (currentActiveTrack?.album.images).asUrlString(
        placeholder: ImagePlaceholder.albumArt,
      ),
      [currentActiveTrack?.album.images],
    );

    useEffect(() {
      for (final renderView in WidgetsBinding.instance.renderViews) {
        renderView.automaticSystemUiAdjustment = false;
      }

      return () {
        for (final renderView in WidgetsBinding.instance.renderViews) {
          renderView.automaticSystemUiAdjustment = true;
        }
      };
    }, [panelController.isAttached && panelController.isPanelOpen]);

    return AppPopScope(
      canPop: false,
      onPopInvoked: (didPop) async {
        await panelController.close();
      },
      child: SurfaceCard(
        borderWidth: 0,
        surfaceOpacity: 0.9,
        padding: EdgeInsets.zero,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          headers: [
            // The header's two controls must clear the STATUS BAR (owner report,
            // 2026-12-12): the collapse arrow and the (i) button were drawn level with
            // the battery icon, which overlapped them.
            //
            // `MediaQuery.padding` is what SafeArea consumes, and an ancestor (the
            // sliding panel / Scaffold header) can zero it - which is exactly how a
            // SafeArea here ended up applying nothing. `viewPadding` is the device's
            // own inset and cannot be removed, so the row is positioned from it
            // directly, plus a small gap so the controls are not flush against the
            // status bar.
            Padding(
              padding: EdgeInsets.only(
                // The RAW FlutterView inset (not MediaQuery) is read first: an ancestor
                // can hand a stripped MediaQuery down to this subtree, and the player
                // lives inside the sliding panel, which is exactly the kind of ancestor
                // that does. playerHeaderInsetFor merges the two and applies the 40dp
                // fallback when a device reports nothing at all (owner report 2026-12-14
                // - a 6.6in Samsung still overlapped at 28dp).
                top: playerHeaderInsetFor(context),
                // Horizontal insets are kept so a landscape display cutout still
                // pushes the controls inward, exactly as the replaced SafeArea did.
                left: MediaQuery.of(context).viewPadding.left,
                right: MediaQuery.of(context).viewPadding.right,
              ),
              child: TitleBar(
                surfaceOpacity: 0,
                surfaceBlur: 0,
                leading: [
                  PlayerCircleShell(
                    child: IconButton.ghost(
                      size: playerButtonSize,
                      icon: const PlayerGlyph(SangeetIcons.angleDown),
                      onPressed: panelController.close,
                    ),
                  )
                ],
                // The (i) button moved to the title row (owner reference, 2026-12-18):
                // the header now carries only the collapse arrow.
                trailing: const [],

              ),
            ),
          ],
          child: SingleChildScrollView(
            controller: scrollController,
            child: Padding(
              padding: const EdgeInsets.all(8.0),
              child: Column(
                children: [
                  Container(
                    margin: const EdgeInsets.all(8),
                    constraints:
                        // 270 (was 300) so the volume bar fits on a 720x1600 screen
                        // without scrolling (owner report, 2026-12-18).
                        const BoxConstraints(maxHeight: 270, maxWidth: 270),
                    // THE CREAM FRAME AROUND THE COVER (owner reference, 2026-12-12).
                    //
                    // The reference does not show the artwork flush to its own edge: it
                    // sits inside a pale mat with a soft drop shadow, and the mat is what
                    // gives the cover its "print" look. So the frame is painted HERE, by
                    // the same Container that already owned the shadow - the artwork
                    // keeps its own 20dp radius inside a 7dp cream border.
                    //
                    // Nothing else about the cover moved: same 300dp cap, same margin,
                    // same ClipRRect radius for the artwork, same "Set as Wallpaper" band
                    // pinned to its bottom edge (which still inherits that radius, because
                    // it lives inside this ClipRRect).
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFDF8),
                      borderRadius: BorderRadius.circular(26),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withAlpha(38),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: Stack(
                        children: [
                          UniversalImage(
                            path: albumArt,
                            coverPixels: CoverRendition.hero,
                            placeholder: Assets.images.albumPlaceholder.path,
                            fit: BoxFit.cover,
                          ),
                          // "Set as Wallpaper" across the BOTTOM OF THE COVER
                          // (owner reference, 2026-12-11): the listener is looking at
                          // this artwork, so the action belongs on it rather than in
                          // the secondary glyph row. It renders nothing for a track
                          // with no admin-uploaded wallpapers, so the cover is
                          // untouched for the rest of the catalogue.
                          //
                          // Bottom-aligned inside the existing ClipRRect, so the band
                          // inherits the cover's rounded corners and can never bleed
                          // past the artwork's edge.
                          const Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: PlayerWallpaperBar(),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  // Original / Karaoke switch. ALWAYS rendered (owner's round-5
                  // item 16): the Karaoke tab must appear next to "Original" on
                  // every track, greyed out and not clickable when the database
                  // has no karaoke file, instead of vanishing - a tab that comes
                  // and goes reads as a lost feature. `_ToggleButton` already
                  // dims its label and refuses taps when `enabled` is false, so
                  // the only change needed here is to stop hiding the row.
                  _OriginalKaraokeToggle(karaokeAvailable: karaokeAvailable),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.centerLeft,
                    child: Row(
                      children: [
                        Expanded(
                          child: AutoSizeText(
                            currentActiveTrack?.name ?? context.l10n.not_playing,
                            style: const TextStyle(fontSize: 22),
                            maxFontSize: 22,
                            maxLines: 1,
                            textAlign: TextAlign.start,
                          ),
                        ),
                        // (i) DETAILS BUTTON, at the right of the title row (owner
                        // reference, 2026-12-18). It used to live in the header; the
                        // reference puts it here, plain (no ring), and the header keeps
                        // only the collapse arrow. Same dialog, same tooltip, same
                        // condition as before.
                        if (!isLocalTrack)
                          Tooltip(
                            tooltip: TooltipContainer(
                              child: Text(context.l10n.details),
                            ).call,
                            child: PlayerCircleShell(
                              child: IconButton.ghost(
                                size: playerButtonSize,
                                icon: const PlayerGlyph(SangeetIcons.info),
                                onPressed: currentActiveTrackSource == null
                                    ? null
                                    : () {
                                        showDialog(
                                            context: context,
                                            builder: (context) {
                                              return TrackDetailsDialog(
                                                track: currentActiveTrack
                                                    as SangeetFullTrackObject,
                                              );
                                            });
                                      },
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  // ALIGNED GRID (owner request, 2026-12-09). Both rows below sit
                  // on the SAME five equal slots, so download↔shuffle,
                  // timer↔previous, heart↔play, add-to-playlist↔next and
                  // share↔repeat share one centre line. `spaceEvenly` could not do
                  // that: it distributes the free SPACE, not the centres, and the
                  // two rows hold children of different widths.
                  const PlayerControls(alignSlots: true),
                  const SizedBox(height: 8),
                  const PlayerActions(
                    alignSlots: true,
                    showQueue: false,
                    // Share moved onto the icon line (round-5, item 15).
                    showShare: true,
                  ),
                  const SizedBox(height: 6),
                  // MIRROR-SYMMETRIC THIRD LINE (owner request, 2026-12-09).
                  //
                  // The Queue glyph sat ~30 px from the left edge while the Lyrics
                  // glyph sat ~170 px from the right, because both items were
                  // left-aligned in their slots and the glyph is each item's
                  // LEADING element: that puts the left item's glyph at its slot's
                  // start, but pushes the right item's glyph one label-width inward
                  // from its slot's end.
                  //
                  // No arrangement of "glyph then label" can fix that - the same
                  // label width always separates the right glyph from the edge - so
                  // the row is made mirror-symmetric instead: Queue keeps its glyph
                  // on the outside (left) and Lyrics puts its glyph on the outside
                  // (right). Both glyphs are then pinned to the row's own edges and
                  // are equidistant in EVERY locale, whatever the labels say.
                  //
                  // The slots stay equal, so the middle action is exactly centred,
                  // and both outer items are pinned to their own slot's outer edge.
                  // Owner follow-up (2026-12-09): both glyphs sat too close to their
                  // own screen edge. The row is inset SYMMETRICALLY - one padding on
                  // the Row, not one per item - so the Queue glyph and the Lyrics
                  // glyph move inward by exactly the same amount and stay
                  // equidistant, which is the property the mirror above exists to
                  // guarantee. 12dp more per side: enough to stop the glyphs hugging
                  // the edge, small enough that the middle action stays centred.
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            // The owner's reference (2026-12-12) puts each of these
                            // three actions in a thin rounded PILL, matching the rings
                            // on the two rows above.
                            child: _PlayerPill(
                              child: _PlayerTextAction(
                                icon: SangeetIcons.queue,
                                label: context.l10n.queue,
                                onPressed: () {
                                  if (!context.mounted) return;
                                  context.pushRoute(const PlayerQueueRoute());
                                },
                              ),
                            ),
                          ),
                        ),
                        // THIRD LINE (owner's round-5 item 15): Queue, Add
                        // Ringtone, Lyrics - all labelled. Ringtone lives here and
                        // nowhere else now, and shows as a disabled button when the
                        // track has no ringtone file, so the row keeps three slots.
                        // Its label scales down rather than wrapping (see
                        // RingtoneActionButton), which is what makes an equal third
                        // enough for "Add Ringtone" on a 720 px device.
                        const Expanded(
                          child: Center(
                            child: _PlayerPill(
                              child: RingtoneActionButton(showLabel: true),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: _PlayerPill(
                              child: _PlayerTextAction(
                                icon: SangeetIcons.music,
                                label: context.l10n.lyrics,
                                // Glyph on the OUTSIDE, so it mirrors the Queue item.
                                iconAfterLabel: true,
                                onPressed: () {
                                  if (!context.mounted) return;
                                  context.pushRoute(const PlayerLyricsRoute());
                                },
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Consumer(builder: (context, ref, _) {
                      final volume = ref.watch(volumeProvider);
                      return VolumeSlider(
                        fullWidth: true,
                        value: volume,
                        onChanged: (value) {
                          ref.read(volumeProvider.notifier).setVolume(value);
                        },
                      );
                    }),
                  ),
                  // Extra breathing room under the volume slider so it never sits
                  // flush against the bottom edge (owner's round-5 item 28). The page
                  // is already inside a SafeArea, so the system inset is handled; this
                  // is the visual gap on top of it.
                  // 16 (was 44): the bar itself now sits clear of the bottom edge on a
                  // 720x1600 screen instead of the whole row falling below the fold.
                  const Gap(16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Original / Karaoke switch shown between the cover art and the track name.
/// A rectangle to anchor the share sheet popover to, from [context]'s own box.
///
/// A labelled action on the full player's third line, drawn WITHOUT a box.
///
/// Owner's round-5 item 28. The three boxed buttons (Queue / Add Ringtone / Lyrics)
/// each carried a border plus filled padding, which made the row taller than it needed
/// to be and pushed the volume slider down against the bottom edge of the screen. A
/// ghost button keeps the same icon, the same label and the same tap target, without
/// the border - so the row is shorter, the volume slider lifts clear, and the two
/// neighbouring surfaces stay visually quiet next to the artwork.
class _PlayerTextAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  /// Put the glyph AFTER the label instead of before it.
  ///
  /// Owner's 2026-12-09 alignment request. The full player's third line is
  /// mirror-symmetric: Queue carries its glyph on the outside (left) and Lyrics
  /// carries its glyph on the outside (right), so the two glyphs are the same
  /// distance from their respective screen edges. With both glyphs leading, the
  /// right-hand one is always one label-width away from the edge, which is the
  /// asymmetry that was reported. Defaults to false so every other use of this
  /// widget is unchanged.
  final bool iconAfterLabel;

  const _PlayerTextAction({
    required this.icon,
    required this.label,
    this.onPressed,
    this.iconAfterLabel = false,
  });

  @override
  Widget build(BuildContext context) {
    final glyph = PlayerGlyph(icon);
    return Button.ghost(
      // Vertical padding keeps a comfortable tap target now that the box is gone;
      // without it the row would shrink to the glyph's own height.
      style: ButtonVariance.ghost.copyWith(
        padding: (context, _, __) => const EdgeInsets.symmetric(vertical: 8),
      ),
      leading: iconAfterLabel ? null : glyph,
      trailing: iconAfterLabel ? glyph : null,
      onPressed: onPressed,
      // Scales down rather than wrapping, exactly like the boxed version did, so a
      // longer locale can never make the label three lines tall (measured: "Add
      // Ringtone" wrapped to 3 lines before this rule existed).
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.center,
        child: Text(label),
      ),
    );
  }
}

/// "Original" is the default (current playback, unchanged). "Karaoke" replays
/// the track's karaoke variant when one exists; otherwise it is disabled.
class _OriginalKaraokeToggle extends HookConsumerWidget {
  final bool karaokeAvailable;
  const _OriginalKaraokeToggle({required this.karaokeAvailable});

  @override
  Widget build(BuildContext context, ref) {
    final karaoke = useState(false);
    final notifier = ref.read(audioPlayerProvider.notifier);
    final activeTrack = ref.watch(
      audioPlayerProvider.select((s) => s.activeTrack?.id),
    );

    // Reset the toggle to "Original" whenever the playing track changes or
    // karaoke becomes unavailable, so the UI never shows a stale selection.
    useEffect(() {
      karaoke.value = false;
      return null;
    }, [activeTrack, karaokeAvailable]);

    void select(bool k) {
      if (k && !karaokeAvailable) return;
      if (karaoke.value == k) return;
      karaoke.value = k;
      notifier.toggleKaraoke(
        karaoke: k,
        position: audioPlayer.position,
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _ToggleButton(
          label: 'Original',
          selected: !karaoke.value,
          enabled: true,
          onTap: () => select(false),
        ),
        const SizedBox(width: 10),
        _ToggleButton(
          label: 'Karaoke',
          selected: karaoke.value,
          enabled: karaokeAvailable,
          onTap: () => select(true),
        ),
      ],
    );
  }
}

class _ToggleButton extends StatelessWidget {
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _ToggleButton({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? theme.colorScheme.primary : theme.colorScheme.muted,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color:
                selected ? theme.colorScheme.primary : theme.colorScheme.border,
          ),
        ),
        child: Text(
          label,
          style: theme.typography.small.copyWith(
            color: selected
                ? theme.colorScheme.primaryForeground
                : enabled
                    ? theme.colorScheme.mutedForeground
                    : theme.colorScheme.mutedForeground.withValues(alpha: 0.4),
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

/// Gap the full player keeps between the status bar and its own top controls, at
/// scale 1.
const double kPlayerHeaderGap = 6;

/// Top inset the full player's header must clear.
///
/// ## Why the player does not just use SafeArea (owner report, 2026-12-12)
/// The collapse arrow and the (i) button were drawn level with the status bar's battery
/// icon, so the two overlapped. The header WAS wrapped in `SafeArea`, but `SafeArea`
/// consumes `MediaQuery.padding` - and an ancestor (the player's sliding panel /
/// Scaffold header) had already zeroed it, so the SafeArea applied nothing at all.
///
/// `viewPadding` is the device's own inset and survives
/// `MediaQuery.removePadding`, so it always describes the real status bar. The result is
/// that inset plus [kPlayerHeaderGap], which is why the controls sit just below the
/// status icons instead of on top of them.
///
/// Pure, so the relationship is testable without a device.
double playerHeaderTopInset(MediaQueryData mediaQuery, double scale) {
  final view = mediaQuery.viewPadding.top;
  final padding = mediaQuery.padding.top;
  // Either can be the truthful one: `viewPadding` survives removePadding, while some
  // edge-to-edge layouts (a Samsung with a transparent status bar, owner report
  // 2026-12-13) report viewPadding 0 and only fill `padding`. Take the larger.
  final reported = (view.isFinite ? view : 0.0) > (padding.isFinite ? padding : 0.0)
      ? view
      : padding;
  final safe = reported.isFinite && reported > 0 ? reported : 0.0;
  final safeScale = scale > 0 ? scale : 1.0;
  // FLOOR. When the platform reports NO inset at all - which is exactly the case where
  // the old code returned 6dp and the collapse arrow and (i) landed on the status bar -
  // the header still has to clear it. 28dp covers every status bar on 6.0-7.0in devices,
  // so the controls can never sit under the time or the battery.
  // The status bar is a PHYSICAL height: it must not grow with the text scale, which is
  // why only the gap below is scaled.
  // 28dp: the measured status-bar height on the 6.0-7.0 inch handsets the owner reported
  // (a 6.6in Samsung reported 0 insets, a 6.5in one reported its real bar). A device that
  // reports its own inset keeps it - safe > floor wins - so this only lifts the ones
  // that report nothing, matching their layout pixel for pixel.
  // Only a device that reports NOTHING falls back. A device that reports its own bar -
  // the 6.5in handset the owner called pixel-perfect - keeps exactly that value and does
  // not move a single pixel; the 6.6in one, which reports 0, lands on 28dp and therefore
  // at the same 34dp total as its sibling.
  // FLOOR, not fallback: a device that under-reports its bar (a Samsung Galaxy S25
  // Ultra reports less than its real status bar, owner report 2026-12-17) must still
  // clear it. 44dp covers every status bar on 6.0-7.0in handsets.
  final statusBar = safe > kPlayerHeaderFallback ? safe : kPlayerHeaderFallback;
  return statusBar + (kPlayerHeaderGap * safeScale);
}

/// Fallback status-bar height used ONLY when the platform reports no inset at all.
///
/// 28dp was not enough on a 6.6in Samsung (owner report 2026-12-14): its One UI status bar
/// is taller than that at default size, so the header still touched it. 40dp covers the
/// tallest common bars on 6.0-7.0in handsets. A device that reports its own inset - the
/// 6.5in handset that was already pixel-perfect - is unaffected by this constant.
const double kPlayerHeaderFallback = 44;

/// The inset the full player's header needs, reading the RAW view padding as well.
double playerHeaderInsetFor(BuildContext context) {
  final media = MediaQuery.of(context);
  var raw = 0.0;
  try {
    final view = View.of(context);
    final dpr = view.devicePixelRatio;
    if (dpr > 0) raw = view.viewPadding.top / dpr;
  } catch (_) {
    raw = 0;
  }
  final top = raw > media.viewPadding.top ? raw : media.viewPadding.top;
  return playerHeaderTopInset(
    media.copyWith(
      viewPadding: media.viewPadding.copyWith(top: top),
    ),
    Theme.of(context).scaling,
  );
}

/// A no-op wrapper kept so the three bottom actions need no call-site churn.
///
/// HISTORY: the owner's 2026-12-12 reference put Queue / Ringtone / Lyrics inside
/// thin rounded PILLS. A later instruction (same day) removed the outline again, so this
/// wrapper now returns its child and paints nothing - the icons and labels are shown on
/// their own, as the first design had them. It is kept as the single place the outline
/// would be reintroduced, exactly like [PlayerCircleShell].
///
/// It is a plain `Container` rather than a button so it never competes for the tap:
/// the action inside keeps its own gesture, enabled state and semantics, and the pill
/// only paints. Transparent fill, hairline border, fully rounded - the same treatment
/// [PlayerCircleShell] gives the two rows above, in pill form.
class _PlayerPill extends StatelessWidget {
  final Widget child;

  const _PlayerPill({required this.child});

  @override
  Widget build(BuildContext context) => child;
}
