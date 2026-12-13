import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/components/image/universal_image.dart';
import 'package:sangeet/modules/player/player_circle_shell.dart';
import 'package:sangeet/modules/player/player_ui_metrics.dart';
import 'package:sangeet/provider/audio_player/audio_player.dart';
import 'package:sangeet/provider/wallpaper/track_wallpapers.dart';
import 'package:sangeet/services/wallpaper/wallpaper_service.dart';

/// "Set as wallpaper" for the playing track — the ONLY entry point to the
/// per-track wallpapers.
///
/// ## Why the player and not a card
/// The listener is already looking at that artwork full screen when the idea
/// occurs, and every other per-track action (download, like, add to playlist,
/// sleep timer, ringtone) already lives in this row, so it inherits the same glyph
/// size, the same disc and the same behaviour everywhere. A 110dp card is the wrong
/// surface for a second competing control — the same reason the download control
/// was removed from covers.
///
/// ## It renders NOTHING until the track actually has wallpapers
/// The list is fetched for the active track; an empty answer (no wallpapers yet, or
/// migration 060 not applied) returns `SizedBox.shrink()`, so the row looks exactly
/// as it did before this feature existed. That is what makes it safe to ship before
/// any artwork is uploaded.
///
/// The copy is literal English for the same reason the (i)-dialog's "Writer" and
/// "Plays" rows are: the generated localizations carry no wallpaper keys, and
/// adding them would regenerate ~30 translated classes for six strings.
class WallpaperActionButton extends HookConsumerWidget {
  const WallpaperActionButton({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final service = WallpaperService.instance;
    final track = ref.watch(audioPlayerProvider.select((s) => s.activeTrack));
    final trackId = track?.id;

    if (!service.isSupported || trackId == null) {
      return const SizedBox.shrink();
    }

    final wallpapers =
        ref.watch(trackWallpapersProvider(trackId)).asData?.value;
    if (wallpapers == null || wallpapers.isEmpty) {
      return const SizedBox.shrink();
    }

    return Tooltip(
      tooltip: const TooltipContainer(child: Text('Set as wallpaper')).call,
      child: PlayerCircleShell(
        child: IconButton.ghost(
          icon: const PlayerGlyph(SangeetIcons.wallpaper),
          onPressed: () => showTrackWallpaperSheet(
            context: context,
            wallpapers: wallpapers,
          ),
        ),
      ),
    );
  }
}

/// Opens the wallpaper sheet for [wallpapers] and lets the listener pick one.
Future<void> showTrackWallpaperSheet({
  required BuildContext context,
  required List<TrackWallpaper> wallpapers,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => _WallpaperSheet(wallpapers: wallpapers),
  );
}

class _WallpaperSheet extends StatelessWidget {
  final List<TrackWallpaper> wallpapers;

  const _WallpaperSheet({required this.wallpapers});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);

    return AlertDialog(
      surfaceBlur: 0,
      surfaceOpacity: 1,
      title: Row(
        spacing: 8,
        children: [
          const Icon(SangeetIcons.wallpaper),
          Expanded(
            child: Text(
              'Wallpapers',
              style: theme.typography.h4,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: size.width,
        // Two columns of portrait thumbnails: the shape the wallpaper will have on
        // the phone, so the listener picks by eye rather than by filename.
        child: SizedBox(
          height: (size.height * 0.5).clamp(200.0, 460.0),
          child: GridView.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: 0.55,
            ),
            itemCount: wallpapers.length,
            itemBuilder: (context, index) {
              final wallpaper = wallpapers[index];
              return GestureDetector(
                onTap: () => _chooseTarget(context, wallpaper),
                child: ClipRRect(
                  borderRadius: theme.borderRadiusLg,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      UniversalImage(path: wallpaper.url, fit: BoxFit.cover),
                      // A scrim + label keeps the tap affordance visible over any
                      // artwork without dimming the image itself.
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          color: Colors.black.withValues(alpha: 0.45),
                          child: Text(
                            'Set as wallpaper',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.typography.xSmall.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// Home / Lock / Both. The platform keeps the two wallpapers separately
  /// (`FLAG_SYSTEM` / `FLAG_LOCK`), so the choice is real rather than cosmetic.
  Future<void> _chooseTarget(
    BuildContext context,
    TrackWallpaper wallpaper,
  ) async {
    final target = await showDialog<WallpaperTarget>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Set as wallpaper'),
        // THE THREE CHOICES WRAP INSTEAD OF OVERFLOWING (owner report, 2026-12-12:
        // "the Both button is shifted towards the right side of the screen, shift it
        // left so it is not cut"). In `actions` the row is laid out on ONE line, and on
        // a 360dp dialog the third button ran past the right edge and was clipped.
        // A Wrap keeps all three inside the dialog at any width or font scale: they sit
        // on one line when they fit and move to a second line when they do not, so no
        // choice can ever be cut off again.
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Where should this wallpaper go?'),
            const Gap(16),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton(
                  onPressed: () =>
                      Navigator.of(dialogContext).pop(WallpaperTarget.home),
                  child: const Text('Home screen'),
                ),
                TextButton(
                  onPressed: () =>
                      Navigator.of(dialogContext).pop(WallpaperTarget.lock),
                  child: const Text('Lock screen'),
                ),
                Button.primary(
                  onPressed: () =>
                      Navigator.of(dialogContext).pop(WallpaperTarget.both),
                  child: const Text('Both'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (target == null) return;
    if (!context.mounted) return;

    final ok =
        await WallpaperService.instance.setFromUrl(wallpaper.url, target);
    if (!context.mounted) return;
    // `showToast` is the app's own toast (shadcn). Material's SnackBar is not
    // reachable from this import, and the ringtone control reports its result the
    // same way, so both device actions behave identically.
    showToast(
      context: context,
      builder: (context, _) => Text(
        ok ? 'Wallpaper set' : 'Could not set wallpaper',
      ),
    );
  }
}

/// The "Set as Wallpaper" bar drawn across the BOTTOM OF THE COVER on the
/// full-screen player (owner instruction, 2026-12-11).
///
/// ## Why it moved onto the artwork
/// The action used to be one more glyph in the player's secondary row, where it read as
/// a generic control. The owner's reference puts it where the listener is already
/// looking - a full-width band on the bottom edge of the cover, the same place every
/// gallery app puts "set as wallpaper" - so it is unmistakably about THIS artwork.
///
/// ## It still renders nothing without wallpapers
/// Same rule as [WallpaperActionButton]: the sheet would be empty, so a band that did
/// nothing would be a dead control. It appears on every track the admin has given
/// artwork to, and vanishes otherwise.
///
/// The band's colours are fixed rather than themed: it sits on a photograph, so it
/// needs its own contrast (0.62 black over any artwork keeps white text above 4.5:1,
/// the same floor the My Bhakti header uses).
class PlayerWallpaperBar extends HookConsumerWidget {
  const PlayerWallpaperBar({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final service = WallpaperService.instance;
    final track = ref.watch(audioPlayerProvider.select((s) => s.activeTrack));
    final trackId = track?.id;

    if (!service.isSupported || trackId == null) {
      return const SizedBox.shrink();
    }

    final wallpapers =
        ref.watch(trackWallpapersProvider(trackId)).asData?.value;
    if (wallpapers == null || wallpapers.isEmpty) {
      return const SizedBox.shrink();
    }

    return Semantics(
      button: true,
      label: 'Set as Wallpaper',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showTrackWallpaperSheet(
          context: context,
          wallpapers: wallpapers,
        ),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          color: Colors.black.withValues(alpha: 0.62),
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                SangeetIcons.wallpaper,
                size: 18,
                color: Colors.white,
              ),
              Gap(8),
              // FittedBox so a narrow phone shrinks the wording instead of
              // truncating it; the reference shows it on ONE line, centred.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Set as Wallpaper',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                      shadows: [
                        Shadow(color: Color(0x99000000), blurRadius: 3),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
