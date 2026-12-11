import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/modules/player/player_ui_metrics.dart';
import 'package:sangeet/modules/player/ringtone_options.dart';
import 'package:sangeet/provider/audio_player/audio_player.dart';
import 'package:sangeet/services/ringtone/ringtone_service.dart';
import 'package:sangeet/services/ringtone/ringtone_sources.dart';

/// "Ringtone" action, shared by the maximised player (via [PlayerActions]) and
/// the collapsed mini player.
///
/// Renders nothing when ringtones are unsupported on the platform or when the
/// active track has no ringtone file, so the player never shows an action that
/// cannot work. Ringtones need a separate MP3 because Android's RingtoneManager
/// cannot use the streamed .opus original.
///
/// Tapping opens [openRingtoneOptions], which now offers ONLY a ringtone the
/// listener builds themselves: a 25-30 second window, placed anywhere in the
/// full-length MP3 the admin uploaded, adjustable to a hundredth of a second and
/// previewable before it is set (owner instruction, 2026-12-09).
///
/// The ready-made ringtone was removed by that instruction, so a track whose admin
/// upload has no full-length MP3 cannot produce a ringtone - the sheet says so
/// rather than quietly setting a fixed clip.
///
/// ignore: avoid_redundant_argument_values
class RingtoneActionButton extends HookConsumerWidget {
  final ButtonSize size;

  /// Renders as a labelled button ("Ringtone") instead of a bare icon.
  ///
  /// The full player's third row is a row of LABELLED actions (Queue / Add
  /// Ringtone / Lyrics - owner's round-5 item 15), while an icon row wants just
  /// the glyph. In labelled mode an unavailable ringtone is shown DISABLED rather
  /// than hidden, so the row keeps its three evenly spaced slots instead of
  /// reflowing depending on the track.
  final bool showLabel;

  const RingtoneActionButton({
    this.size = ButtonSize.normal,
    this.showLabel = false,
    super.key,
  });

  @override
  Widget build(BuildContext context, ref) {
    final service = RingtoneService.instance;
    final track = ref.watch(audioPlayerProvider.select((s) => s.activeTrack));

    // The model carries BOTH R2 object keys: `ringtoneStoragePath` (the short
    // ready-made clip) and `ringtoneSourceStoragePath` (the FULL-LENGTH MP3 the
    // custom builder cuts from). Both are populated in supabase_data.dart from the
    // list columns.
    //
    // The action is available when EITHER key exists (owner, 2026-12-11). It used to
    // require the clip, which hid the action for a track that had a full-length
    // source but no clip - exactly the case the custom-ringtone feature needs.
    final storagePath = useMemoized(
      () {
        if (track is! SangeetFullTrackObject) return null;
        String? clean(String? value) {
          final trimmed = value?.trim();
          return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
        }

        // The builder works from the full-length source, so prefer it when present.
        return clean(track.ringtoneSourceStoragePath) ??
            clean(track.ringtoneStoragePath);
      },
      [track],
    );

    // WHEN THE MODEL HAS NO KEY, ASK THE SERVER (found on the device, 2026-12-11).
    //
    // The queue is persisted as JSON, so a queue restored from a build that predates
    // `ringtoneSourceStoragePath` carries tracks with that field null - and "Add
    // Ringtone" stayed greyed for `Andala Hamsapai`, a track with no short clip and a
    // perfectly good full-length source. The local key stays authoritative when it is
    // present (no request at all in that case); this fallback keeps the action
    // correct for a stale or partially-built track object.
    //
    // An empty id resolves without touching the network (see fetchRingtoneSources),
    // so watching unconditionally costs nothing and keeps the watches stable.
    final serverCheck = ref.watch(
      ringtoneServerAvailabilityProvider(
        track is SangeetFullTrackObject ? track.id : '',
      ),
    );
    final serverSaysAvailable = serverCheck.asData?.value ?? false;

    final available = service.isSupported &&
        (storagePath != null || serverSaysAvailable);

    if (showLabel) {
      // Borderless, matching the two buttons beside it (owner's round-5 item 28):
      // the boxed row was taller than necessary and pushed the volume slider against
      // the bottom edge of the screen.
      return Button.ghost(
        style: ButtonVariance.ghost.copyWith(
          padding: (context, _, __) => const EdgeInsets.symmetric(vertical: 8),
        ),
        enabled: available,
        leading: const PlayerGlyph(
          SangeetIcons.ringtone,
          size: kPlayerIconSize,
        ),
        onPressed: available
            ? () => openRingtoneOptions(
                  context: context,
                  ref: ref,
                  track: track,
                  storagePath: storagePath ?? '',
                )
            : null,
        // The row's three equal slots give this label ~100 px of text space on a
        // 720 px-wide phone, so a longer wording wrapped onto THREE lines
        // ("Add Ri / ngton / e") and grew to 144 px tall beside neighbours of 80.
        // The label is now the single word the owner asked for ("Ringtone",
        // 2026-12-11); FittedBox(scaleDown) stays so any future wording still
        // occupies one line and cannot push the volume slider off the screen.
        child: const FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.center,
          child: Text('Ringtone'),
        ),
      );
    }

    if (!available) {
      return const SizedBox.shrink();
    }

    return Tooltip(
      tooltip: TooltipContainer(child: Text(context.l10n.set_as_ringtone)).call,
      child: IconButton.ghost(
        size: size,
        // Pinned to the player's own glyph size, like every other control in the
        // action row, so it can never be the odd one out.
        icon: const PlayerGlyph(
          SangeetIcons.ringtone,
          size: kPlayerIconSize,
        ),
        onPressed: () => openRingtoneOptions(
          context: context,
          ref: ref,
          track: track,
          storagePath: storagePath ?? '',
        ),
      ),
    );
  }
}
