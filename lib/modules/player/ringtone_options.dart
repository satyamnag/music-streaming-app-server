import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/modules/monetization/premium_access.dart';
import 'package:sangeet/modules/monetization/ringtone_access.dart';
import 'package:sangeet/services/audio_player/audio_player.dart';
import 'package:sangeet/services/ringtone/ringtone_clip.dart';
import 'package:sangeet/services/ringtone/ringtone_preview.dart';
import 'package:sangeet/services/ringtone/ringtone_service.dart';
import 'package:sangeet/services/ringtone/ringtone_sources.dart';
import 'package:sangeet/services/sourced_track/r2_url.dart';

/// Which ringtone the listener chose to set.
enum RingtoneAction {
  /// The track's own ringtone MP3, used as-is.
  available,

  /// A 25-30 second clip cut out of that MP3.
  custom,
}

/// The single entry point behind the player's ringtone control.
///
/// ## Who may use it
/// Every path here is gated by [RingtoneAccess]: a signed-in listener may set
/// a ringtone from any FREE track, unlimited times; a listener with a paid plan
/// may do the same for any PAID track, unlimited times. A free listener who
/// somehow reaches a paid track's ringtone is told a plan is required instead of
/// being allowed through.
///
/// ## What it offers
///  1. **Use available ringtone** - exactly what this control did before: the
///     track's ringtone MP3 is downloaded and set.
///  2. **Create custom ringtone** - the listener picks a 25-30 second window and
///     that window is cut out of the MP3 (see `ringtone_clip.dart`) and set.
///
/// ## Which file each action works on (owner's round-5 item 25)
/// The track can carry TWO ringtone files, and the sheet asks the on-device
/// server for both when it opens (`ringtone_sources.dart`):
///
///  * **available** uses the short ready-made clip (`ringtone_storage_path`);
///  * **custom** works on the FULL-LENGTH MP3 (`ringtone_source_storage_path`,
///    migration 066) so any 25-30 s piece of the WHOLE song can be chosen, with a
///    play/adjust loop, and falls back to the short clip when the admin has not
///    uploaded a full-length one — which is exactly the pre-item-25 behaviour.
///
/// Nothing is counted, cached or limited: the sheet can be reopened and either
/// action repeated as many times as the listener wants.
Future<void> openRingtoneOptions({
  required BuildContext context,
  required WidgetRef ref,
  required SangeetTrackObject? track,
  required String storagePath,
}) async {
  // Sign-in comes first, exactly as it does for playback: an anonymous session
  // has no account to set a ringtone for.
  if (!await PremiumAccess.requireSignInToPlay(context, ref)) return;
  if (!context.mounted) return;

  final denial = ringtoneAccessDenial(track, ref);
  if (denial == RingtoneAccessDenial.nothingPlaying) return;
  if (denial == RingtoneAccessDenial.paidPlanRequired) {
    _showMessage(
      context,
      'This is a paid track. Upgrade to a paid plan to use its ringtone.',
    );
    return;
  }
  if (denial == RingtoneAccessDenial.signInRequired) return;

  final service = RingtoneService.instance;

  // WRITE_SETTINGS is a special permission granted on a system screen, not a
  // runtime prompt, so the listener has to leave the app once.
  if (!await service.canWrite()) {
    await service.requestWrite();
    if (!context.mounted) return;
    _showMessage(
      context,
      'Allow "modify system settings" for Soulful Bhakti Songs, then tap the '
      'ringtone icon again.',
    );
    return;
  }

  // Both object keys for this track. Bounded and never throwing: on failure the
  // sheet keeps working with the path it already has on the track.
  final sources = await fetchRingtoneSources(track?.id ?? '');
  final clipPath = sources.clip ?? storagePath;
  final windowPath = sources.source ?? storagePath;

  if (!context.mounted) return;
  final action = await showDialog<RingtoneAction>(
    context: context,
    builder: (_) => const _RingtoneActionDialog(),
  );
  if (action == null || !context.mounted) return;

  if (action == RingtoneAction.available) {
    final result = await service.setDefaultFromStoragePath(
      clipPath,
      RingtoneType.ringtone,
    );
    if (!context.mounted) return;
    _showMessage(context, _messageFor(context, result));
    return;
  }

  final result = await showDialog<RingtoneResult>(
    context: context,
    builder: (_) => _CustomRingtoneDialog(
      windowPath: windowPath,
      clipPath: clipPath,
      usesFullSong: sources.source != null,
    ),
  );
  if (result == null || !context.mounted) return;
  _showMessage(context, _messageFor(context, result));
}

/// The app's own toast, used so both device actions (wallpaper and ringtone)
/// report their result the same way.
void _showMessage(BuildContext context, String message) {
  showToast(context: context, builder: (context, _) => Text(message));
}

String _messageFor(BuildContext context, RingtoneResult result) =>
    switch (result) {
      RingtoneResult.success => context.l10n.ringtone_set,
      RingtoneResult.noPermission =>
        'Allow "modify system settings" for Soulful Bhakti Songs, then try again.',
      RingtoneResult.downloadFailed =>
        'Could not load this track\'s ringtone. Check your connection and try '
            'again.',
      RingtoneResult.unsupportedAudio =>
        'This ringtone file cannot be edited on this device.',
      RingtoneResult.sourceTooShort =>
        'This track\'s ringtone is shorter than 25 seconds, so a 25-30 second '
            'custom ringtone cannot be made from it. The available ringtone '
            'still works.',
      RingtoneResult.windowUnavailable =>
        'Could not cut a 25-30 second ringtone from this track.',
      RingtoneResult.writeFailed => 'Could not save the custom ringtone.',
      RingtoneResult.unsupportedPlatform =>
        'Ringtones can only be set on Android.',
      RingtoneResult.storageNotConfigured =>
        'Ringtones are not available in this build.',
      RingtoneResult.nativeFailed => context.l10n.ringtone_failed,
    };

/// Asks which of the two ringtone actions to run.
class _RingtoneActionDialog extends StatelessWidget {
  const _RingtoneActionDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Row(
        spacing: 8,
        children: [
          const Icon(SangeetIcons.ringtone),
          Expanded(
            child: Text(
              'Ringtone',
              style: theme.typography.h4,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _RingtoneOption(
            icon: SangeetIcons.ringtone,
            title: 'Use available ringtone',
            subtitle: "Set this track's ringtone as your default",
            onTap: () =>
                Navigator.of(context).pop(RingtoneAction.available),
          ),
          const Gap(8),
          _RingtoneOption(
            icon: SangeetIcons.timer,
            title: 'Create custom ringtone',
            subtitle: 'Pick your own 25-30 second clip',
            onTap: () => Navigator.of(context).pop(RingtoneAction.custom),
          ),
        ],
      ),
      actions: [
        Button.secondary(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
      ],
    );
  }
}

class _RingtoneOption extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _RingtoneOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Announced as a button (with its title and subtitle) rather than as bare
    // text, so a screen-reader user knows the row is the control to activate.
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Row(
            children: [
              Icon(icon, color: theme.colorScheme.foreground),
              const Gap(12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.typography.base.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Gap(2),
                    Text(
                      subtitle,
                      style: theme.typography.xSmall.copyWith(
                        color: theme.colorScheme.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Picks a 25-30 second window inside the track's ringtone MP3, and lets the
/// listener HEAR it before committing.
///
/// The window's length is constrained to exactly the rule in [RingtoneRules];
/// the actual cut is planned and verified by `ringtone_clip.dart`, so what this
/// screen shows is what gets written.
///
/// ## The play/adjust loop (owner's round-5 item 25)
/// Drag either slider, press **Preview**, listen; the window stops itself at its
/// own end. Drag again, press Preview again — as many times as wanted. Nothing is
/// written and nothing is counted until **Set as ringtone** is pressed.
///
/// [windowPath] is the FULL-LENGTH MP3 when the admin uploaded one (migration
/// 066), so the window can be taken from anywhere in the whole song. [clipPath]
/// remains the short ready-made ringtone, used by the fallback button when the
/// source happens to be too short to cut a 25-30 s clip from.
class _CustomRingtoneDialog extends HookWidget {
  /// The file the window is cut from (full-length source, else the short clip).
  final String windowPath;

  /// The short ready-made ringtone, for the "use this instead" fallback.
  final String clipPath;

  /// True when [windowPath] really is the whole song, so the copy can say so.
  final bool usesFullSong;

  const _CustomRingtoneDialog({
    required this.windowPath,
    required this.clipPath,
    required this.usesFullSong,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final service = RingtoneService.instance;

    final loading = useState(true);
    final source = useState<RingtoneSource?>(null);
    final durationSeconds =
        useState<double>(RingtoneRules.defaultDurationMs / 1000);
    final startSeconds = useState<double>(0);
    final busy = useState(false);
    final error = useState<String?>(null);

    // The audition player and whether a window is sounding right now.
    final previewing = useState(false);
    final preview = useMemoized(RingtonePreview.new, const []);

    // A sheet that closes mid-audition must not leave a player running.
    useEffect(() {
      return () {
        unawaited(preview.dispose());
      };
    }, const []);

    useEffect(() {
      var cancelled = false;
      Future<void>(() async {
        RingtoneSource? measured;
        try {
          measured = await service.inspectSource(windowPath);
        } catch (_) {
          measured = null;
        }
        if (cancelled) return;
        source.value = measured;
        loading.value = false;
      });
      return () => cancelled = true;
    }, [windowPath]);

    final sourceMs = source.value?.durationMs ?? 0;
    final canCustomize =
        source.value != null && source.value!.canCreateCustom && !loading.value;

    // The window the listener can actually have: at most 30 s, at least 25 s,
    // never longer than the source itself, and never past its end.
    final chosenMs = (durationSeconds.value * 1000).round();
    final effectiveDurationMs =
        sourceMs > 0 && sourceMs < chosenMs ? sourceMs : chosenMs;
    final maxStartMs =
        sourceMs > effectiveDurationMs ? sourceMs - effectiveDurationMs : 0;
    final effectiveStartMs = startSeconds.value * 1000 > maxStartMs
        ? maxStartMs
        : (startSeconds.value * 1000).round();

    /// Plays or stops the window as it is right now.
    ///
    /// Pauses the running song first (an audition must not play over the queue)
    /// and resumes it when the window ends, so nothing is lost by listening.
    Future<void> togglePreview() async {
      if (previewing.value) {
        previewing.value = false;
        await preview.stop();
        return;
      }
      final url = r2StreamUrl(windowPath);
      if (url == null) {
        error.value = 'Could not load this track\'s ringtone. Check your '
            'connection and try again.';
        return;
      }
      error.value = null;
      final wasPlaying = audioPlayer.isPlaying;
      if (wasPlaying) {
        try {
          await audioPlayer.pause();
        } catch (_) {
          // A queue that cannot be paused is not a reason to refuse a preview.
        }
      }
      previewing.value = true;
      final started = await preview.play(
        url: url,
        startMs: effectiveStartMs,
        durationMs: effectiveDurationMs,
        onStopped: () {
          previewing.value = false;
          if (wasPlaying) unawaited(audioPlayer.resume());
        },
      );
      if (!started) {
        previewing.value = false;
        if (wasPlaying) unawaited(audioPlayer.resume());
        error.value = 'Could not preview this window. Check your connection and '
            'try again.';
      }
    }

    /// Any change to the window invalidates what is being heard, so it stops.
    void stopPreviewIfPlaying() {
      if (!previewing.value) return;
      previewing.value = false;
      unawaited(preview.stop());
    }

    Widget body;
    if (loading.value) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (source.value == null) {
      body = Text(
        'Could not load this track\'s ringtone. Check your connection and try '
        'again.',
        style: theme.typography.small,
      );
    } else if (!source.value!.canCreateCustom) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'This track\'s ringtone is ${_formatMs(sourceMs)} long. A custom '
            'ringtone must be 25-30 seconds, so one cannot be cut from it.',
            style: theme.typography.small,
          ),
          const Gap(12),
          Button.primary(
            onPressed: busy.value
                ? null
                : () async {
                    busy.value = true;
                    final result = await service.setDefaultFromStoragePath(
                      clipPath,
                      RingtoneType.ringtone,
                    );
                    busy.value = false;
                    if (!context.mounted) return;
                    Navigator.of(context).pop(result);
                  },
            child: const Text('Use available ringtone'),
          ),
        ],
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            usesFullSong
                ? 'Pick any 25-30 second piece of the whole song. Preview it, '
                    'adjust, preview again, then set it.'
                : 'Pick a 25-30 second piece. Preview it, adjust, preview again, '
                    'then set it.',
            style: theme.typography.xSmall.copyWith(
              color: theme.colorScheme.mutedForeground,
            ),
          ),
          const Gap(12),
          Text(
            'Ringtone length: ${_formatMs(effectiveDurationMs)} '
            '(must be 25-30 seconds)',
            style: theme.typography.small.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          Slider(
            min: RingtoneRules.minDurationMs / 1000,
            max: RingtoneRules.maxDurationMs / 1000,
            divisions: 5,
            value: SliderValue.single(durationSeconds.value),
            onChanged: (value) {
              stopPreviewIfPlaying();
              durationSeconds.value = value.value
                  .clamp(
                    RingtoneRules.minDurationMs / 1000,
                    RingtoneRules.maxDurationMs / 1000,
                  )
                  .toDouble();
            },
          ),
          const Gap(8),
          Text(
            'Start: ${_formatMs(effectiveStartMs)} - '
            '${_formatMs(effectiveStartMs + effectiveDurationMs)}',
            style: theme.typography.small.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          if (maxStartMs > 0)
            Slider(
              min: 0,
              max: maxStartMs / 1000,
              value: SliderValue.single(
                (effectiveStartMs / 1000).clamp(0, maxStartMs / 1000).toDouble(),
              ),
              onChanged: (value) {
                stopPreviewIfPlaying();
                startSeconds.value = value.value;
              },
            )
          else
            Text(
              'This ringtone is ${_formatMs(sourceMs)} long, so the whole file '
              'is used.',
              style: theme.typography.xSmall.copyWith(
                color: theme.colorScheme.mutedForeground,
              ),
            ),
          const Gap(8),
          // The play/adjust loop. Same button for play and stop, so the listener
          // never has to find two controls.
          Button.secondary(
            onPressed: busy.value ? null : togglePreview,
            leading: Icon(
              previewing.value ? SangeetIcons.pause : SangeetIcons.play,
            ),
            child: Text(previewing.value ? 'Stop preview' : 'Preview this piece'),
          ),
          if (error.value != null) ...[
            const Gap(8),
            Text(
              error.value!,
              style: theme.typography.xSmall.copyWith(
                color: theme.colorScheme.destructive,
              ),
            ),
          ],
        ],
      );
    }

    return AlertDialog(
      title: Row(
        spacing: 8,
        children: [
          const Icon(SangeetIcons.ringtone),
          Expanded(
            child: Text(
              'Custom ringtone',
              style: theme.typography.h4,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(width: 360, child: body),
      actions: [
        Button.secondary(
          onPressed: busy.value
              ? null
              : () async {
                  // Stop the audition before the sheet closes, so a preview never
                  // outlives the control that started it.
                  previewing.value = false;
                  await preview.stop();
                  if (!context.mounted) return;
                  Navigator.of(context).pop();
                },
          child: Text(context.l10n.cancel),
        ),
        if (canCustomize)
          Button.primary(
            onPressed: busy.value || sourceMs < RingtoneRules.minDurationMs
                ? null
                : () async {
                    busy.value = true;
                    error.value = null;
                    stopPreviewIfPlaying();
                    final result = await service.setCustomFromStoragePath(
                      windowPath,
                      startMs: effectiveStartMs,
                      durationMs: effectiveDurationMs,
                      type: RingtoneType.ringtone,
                    );
                    busy.value = false;
                    if (!context.mounted) return;
                    if (result == RingtoneResult.success) {
                      Navigator.of(context).pop(result);
                      return;
                    }
                    // Keep the dialog open so the listener can pick another
                    // window without re-opening the whole flow.
                    error.value = _messageFor(context, result);
                  },
            child: busy.value
                ? const SizedBox(
                    height: 16,
                    width: 16,
                    child: CircularProgressIndicator(),
                  )
                : const Text('Set as ringtone'),
          ),
      ],
    );
  }
}

/// `m:ss` for a millisecond offset, so a window reads like a track position
/// rather than a raw number of milliseconds.
String _formatMs(int ms) {
  final totalSeconds = ms < 0 ? 0 : ms ~/ 1000;
  final minutes = totalSeconds ~/ 60;
  final seconds = totalSeconds % 60;
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}
