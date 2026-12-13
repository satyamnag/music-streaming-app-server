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

/// Opens the custom-ringtone builder for [track].
///
/// ## What this offers now (owner instruction, 2026-12-09)
/// **Only a ringtone the listener builds themselves**, cut from the FULL-LENGTH MP3
/// the admin uploaded (`ringtone_source_storage_path`, migration 066):
///
///  * pick a length between 25 and 30 seconds;
///  * drag the window anywhere in the song;
///  * nudge its start point in **10 ms steps** (one hundredth of a second) with the
///    up/down arrows, on top of the slider's coarse movement;
///  * preview it, adjust, preview again, then set it.
///
/// The ready-made ringtone is GONE by the owner's instruction: there is no "use the
/// available ringtone" option any more, and no fallback to the short clip. A track
/// whose admin upload has no full-length MP3 therefore offers no ringtone at all,
/// which is the honest outcome - a fixed clip is no longer part of the feature.
///
/// Everything that actually cuts the file lives in `ringtone_clip.dart`, so what this
/// sheet shows is what gets written.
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

  // The full-length source is REQUIRED now: the builder cuts the listener's own
  // window out of it. `clip` is deliberately not read any more.
  final sources = await fetchRingtoneSources(track?.id ?? '');
  if (!context.mounted) return;
  if (sources.source == null) {
    _showMessage(
      context,
      'This track has no full-length audio uploaded, so a custom ringtone '
      'cannot be made from it yet.',
    );
    return;
  }

  final result = await showDialog<RingtoneResult>(
    context: context,
    builder: (_) => _RingtoneBuilder(
      sourcePath: sources.source!,
      // The track's name goes into the saved file's name (owner, 2026-12-12):
      // soulfulbhakti-ringtone-<trackname>-<from>-<to> in the phone's Sounds list.
      trackName: track?.name ?? '',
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
        'Could not load this track\'s audio. Check your connection and try again.',
      RingtoneResult.unsupportedAudio =>
        'This audio file cannot be edited on this device.',
      RingtoneResult.sourceTooShort =>
        'This track\'s audio is shorter than 25 seconds, so a custom ringtone '
            'cannot be made from it.',
      RingtoneResult.windowUnavailable =>
        'Could not cut that window from this track. Try a different start point.',
      RingtoneResult.writeFailed => 'Could not save the custom ringtone.',
      RingtoneResult.unsupportedPlatform =>
        'Ringtones can only be set on Android.',
      RingtoneResult.storageNotConfigured =>
        'Ringtones are not available in this build.',
      RingtoneResult.nativeFailed => context.l10n.ringtone_failed,
    };

/// One press of the start-point arrows: 10 ms, i.e. one hundredth of a second.
///
/// Public so the precision the owner asked for is a single number the UI and its
/// tests both read, instead of a literal repeated in two places.
const int kRingtoneStepMs = 10;

/// `m:ss` for a length, used on the duration chips and the window summary.
String formatRingtoneLength(int ms) {
  final total = (ms / 1000).round();
  final m = total ~/ 60;
  final s = total % 60;
  return m == 0 ? '${s}s' : '$m:${s.toString().padLeft(2, '0')}';
}

/// ``m:ss.cc`` - minutes, seconds and HUNDREDTHS, which is the precision the start
/// point is adjustable to (10 ms per step). 2:32.90 is 2 min 32 s 900 ms.
String formatRingtoneStart(int ms) {
  final clamped = ms < 0 ? 0 : ms;
  final m = clamped ~/ 60000;
  final s = (clamped % 60000) ~/ 1000;
  final cs = (clamped % 1000) ~/ 10;
  return '$m:${s.toString().padLeft(2, '0')}.${cs.toString().padLeft(2, '0')}';
}

/// `mm:ss` for the preview countdown beside the Preview button.
///
/// Ceiling rather than floor, and two digits each, so the last second of a window reads
/// "00:01" and the display reaches "00:00" only when the audition is over - a floor would
/// show "00:00" for a second while the audio was still playing.
String formatRingtoneCountdown(double milliseconds) {
  final ms = milliseconds.isFinite && milliseconds > 0 ? milliseconds : 0.0;
  final totalSeconds = (ms / 1000).ceil();
  final m = totalSeconds ~/ 60;
  final s = totalSeconds % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// The custom-ringtone builder.
///
/// Designed around the three things the listener does, in order: choose a length,
/// place the window, hear it. The start point is the only fiddly value, so it gets
/// the most attention - a coarse slider for the big moves and a dedicated stepper
/// for the last hundredths.
class _RingtoneBuilder extends HookWidget {
  /// The full-length MP3 the window is cut from.
  final String sourcePath;

  /// The track's own name, used for the name the system shows for the clip.
  final String trackName;

  const _RingtoneBuilder({
    required this.sourcePath,
    required this.trackName,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final service = RingtoneService.instance;

    final loading = useState(true);
    final sourceMs = useState(0);
    final lengthMs = useState(RingtoneRules.defaultDurationMs);
    final startMs = useState(0);
    final busy = useState(false);
    final error = useState<String?>(null);

    final previewing = useState(false);
    final preview = useMemoized(RingtonePreview.new, const []);

    // How much of the window is left, shown beside the Preview button (owner's
    // reference, 2026-12-12: "put a timer here"). Cosmetic: the audition already stops
    // itself at the window's end - this only shows the listener how long the piece they
    // are hearing actually is.
    final previewRemainingMs = useState<double>(0);
    final countdownTimer = useRef<Timer?>(null);

    void stopCountdown() {
      countdownTimer.value?.cancel();
      countdownTimer.value = null;
      previewRemainingMs.value = 0;
    }

    void startCountdown(int windowMs) {
      stopCountdown();
      previewRemainingMs.value = windowMs.toDouble();
      countdownTimer.value = Timer.periodic(
        const Duration(milliseconds: 200),
        (timer) {
          final left = previewRemainingMs.value - 200;
          if (left <= 0) {
            timer.cancel();
            countdownTimer.value = null;
            previewRemainingMs.value = 0;
          } else {
            previewRemainingMs.value = left;
          }
        },
      );
    }

    // A sheet that closes mid-audition must not leave a player or a timer running.
    useEffect(() {
      return () {
        countdownTimer.value?.cancel();
        countdownTimer.value = null;
        unawaited(preview.dispose());
      };
    }, const []);

    useEffect(() {
      var cancelled = false;
      Future<void>(() async {
        RingtoneSource? measured;
        try {
          measured = await service.inspectSource(sourcePath);
        } catch (_) {
          measured = null;
        }
        if (cancelled) return;
        sourceMs.value = measured?.durationMs ?? 0;
        // Never ask for more audio than the file holds.
        if (sourceMs.value > 0 && lengthMs.value > sourceMs.value) {
          lengthMs.value = sourceMs.value;
        }
        loading.value = false;
      });
      return () => cancelled = true;
    }, [sourcePath]);

    final totalMs = sourceMs.value;
    final maxStart = totalMs > lengthMs.value ? totalMs - lengthMs.value : 0;
    final start = startMs.value.clamp(0, maxStart);
    final end = start + lengthMs.value;
    final canBuild = totalMs >= RingtoneRules.minDurationMs;

    void setStart(int value) {
      if (previewing.value) {
        previewing.value = false;
        stopCountdown();
        unawaited(preview.stop());
      }
      // Snap to the step so the readout is EXACTLY the value that will be cut: a
      // drag would otherwise produce a start like 12,347 ms while the readout says
      // 12.34.
      final snapped = (value / kRingtoneStepMs).round() * kRingtoneStepMs;
      startMs.value = snapped.clamp(0, maxStart);
    }

    Future<void> togglePreview() async {
      if (previewing.value) {
        previewing.value = false;
        stopCountdown();
        await preview.stop();
        return;
      }
      final url = r2StreamUrl(sourcePath);
      if (url == null) {
        error.value = 'Could not load this track\'s audio. Check your '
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
      startCountdown(lengthMs.value);
      final started = await preview.play(
        url: url,
        startMs: start,
        durationMs: lengthMs.value,
        onStopped: () {
          previewing.value = false;
          stopCountdown();
          if (wasPlaying) unawaited(audioPlayer.resume());
        },
      );
      if (!started) {
        previewing.value = false;
        stopCountdown();
        if (wasPlaying) unawaited(audioPlayer.resume());
        error.value = 'Could not preview this window. Check your connection and '
            'try again.';
      }
    }

    Widget body;
    if (loading.value) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (totalMs <= 0) {
      body = Text(
        'Could not read this track\'s audio. Check your connection and try again.',
        style: theme.typography.small,
      );
    } else if (!canBuild) {
      body = Text(
        'This track\'s audio is ${formatRingtoneLength(totalMs)} long. A custom ringtone '
        'must be 25-30 seconds, so one cannot be made from it.',
        style: theme.typography.small,
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Make your own ringtone from the whole song.',
            style: theme.typography.xSmall.copyWith(
              color: theme.colorScheme.mutedForeground,
            ),
          ),
          const Gap(14),

          // ---- 1. Length -------------------------------------------------
          Text(
            'Length',
            style: theme.typography.small.copyWith(fontWeight: FontWeight.w600),
          ),
          const Gap(6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var seconds = 25; seconds <= 30; seconds++)
                _LengthChip(
                  label: '${seconds}s',
                  selected: lengthMs.value == seconds * 1000,
                  // A chip longer than the file itself is not selectable.
                  enabled: totalMs >= seconds * 1000,
                  onTap: () {
                    if (previewing.value) {
                      previewing.value = false;
                      unawaited(preview.stop());
                    }
                    lengthMs.value = seconds * 1000;
                    // Keep the window inside the song after a length change.
                    final newMax = totalMs > lengthMs.value
                        ? totalMs - lengthMs.value
                        : 0;
                    if (startMs.value > newMax) startMs.value = newMax;
                  },
                ),
            ],
          ),
          const Gap(16),

          // ---- 2. Where it starts ----------------------------------------
          Row(
            children: [
              Text(
                'Start point',
                style:
                    theme.typography.small.copyWith(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Text(
                '${formatRingtoneLength(lengthMs.value)} window',
                style: theme.typography.xSmall.copyWith(
                  color: theme.colorScheme.mutedForeground,
                ),
              ),
            ],
          ),
          const Gap(8),
          // The whole song as a bar, with the chosen window drawn on it - and, since
          // the owner's 2026-12-12 revision, the CONTROL as well: dragging it slides
          // the window, and the separate horizontal slider that used to sit under it
          // is gone (the reference marks it "remove this horizontal slider").
          _TimelineBar(
            totalMs: totalMs,
            startMs: start,
            lengthMs: lengthMs.value,
            onScrub: (fraction) {
              // The window follows the finger: the touch becomes the window's centre,
              // clamped so it can never poke past either end of the song.
              final target =
                  (fraction * totalMs).round() - lengthMs.value ~/ 2;
              setStart(target);
            },
          ),
          // The precise control: 10 ms per press, with the readout in the same
          // units, so a press always changes a digit the listener can see.
          Row(
            children: [
              _StepButton(
                icon: SangeetIcons.remove,
                label: 'Move the start 10 milliseconds earlier',
                onPressed:
                    start > 0 ? () => setStart(start - kRingtoneStepMs) : null,
              ),
              Expanded(
                child: Column(
                  children: [
                    Text(
                      formatRingtoneStart(start),
                      textAlign: TextAlign.center,
                      style: theme.typography.h4.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      'start of the window',
                      textAlign: TextAlign.center,
                      style: theme.typography.xSmall.copyWith(
                        color: theme.colorScheme.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              _StepButton(
                icon: SangeetIcons.add,
                label: 'Move the start 10 milliseconds later',
                onPressed: start < maxStart ? () => setStart(start + kRingtoneStepMs) : null,
              ),
            ],
          ),
          const Gap(2),
          Center(
            child: Text(
              'Each tap moves 10 ms (1/100 s). Ends at ${formatRingtoneStart(end)}.',
              textAlign: TextAlign.center,
              style: theme.typography.xSmall.copyWith(
                color: theme.colorScheme.mutedForeground,
              ),
            ),
          ),
          const Gap(14),

          // ---- 3. Hear it --------------------------------------------------
          // The preview button and, while it plays, the time left in the window. The
          // "To the start" / "To the end" pair that used to sit above this is gone
          // (owner's reference, 2026-12-12): the draggable bar and the 10 ms stepper
          // already reach both ends, so the two buttons were redundant.
          Row(
            children: [
              Expanded(
                child: Button.secondary(
                  onPressed: busy.value ? null : togglePreview,
                  leading: Icon(
                    previewing.value ? SangeetIcons.pause : SangeetIcons.play,
                  ),
                  child: Text(
                    previewing.value ? 'Stop preview' : 'Preview this piece',
                  ),
                ),
              ),
              if (previewing.value) ...[
                const Gap(10),
                // Tabular figures so the countdown does not jitter as digits change.
                Text(
                  formatRingtoneCountdown(previewRemainingMs.value),
                  style: theme.typography.h4.copyWith(
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.primary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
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
      // SCROLLABLE CONTENT (device report, 2026-12-12).
      //
      // The Column below is taller than a small phone allows. Measured on this
      // 720x1600 device: the builder painted down to ~y1130 while the dialog's own box
      // ended near y950. Flutter still PAINTS an overflowing child, but the parent's hit
      // box stays at its constrained height - so Preview, Cancel and Set as ringtone were
      // visible and unclickable, while the length chips and the 10 ms steppers above them
      // worked. Confirmed on the device: taps on those three did nothing, a tap outside
      // on the barrier dismissed the sheet normally.
      //
      // A SingleChildScrollView bounds the body to the height the dialog actually has, so
      // every control sits inside the hit box whatever the screen size or font scale.
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(child: body),
      ),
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
        if (canBuild)
          Button.primary(
            onPressed: busy.value
                ? null
                : () async {
                    busy.value = true;
                    error.value = null;
                    if (previewing.value) {
                      previewing.value = false;
                      await preview.stop();
                    }
                    final result = await service.setCustomFromStoragePath(
                      sourcePath,
                      startMs: start,
                      durationMs: lengthMs.value,
                      trackName: trackName,
                      type: RingtoneType.ringtone,
                    );
                    busy.value = false;
                    if (!context.mounted) return;
                    if (result == RingtoneResult.success) {
                      Navigator.of(context).pop(result);
                      return;
                    }
                    // Keep the sheet open so another window can be tried without
                    // starting the whole flow again.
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

/// One length option (25s … 30s).
class _LengthChip extends StatelessWidget {
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _LengthChip({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foreground = selected
        ? theme.colorScheme.primaryForeground
        : enabled
            ? theme.colorScheme.foreground
            : theme.colorScheme.mutedForeground.withValues(alpha: 0.6);

    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? theme.colorScheme.primary
                : theme.colorScheme.muted.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.border,
            ),
          ),
          child: Text(
            label,
            style: theme.typography.small.copyWith(
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: foreground,
            ),
          ),
        ),
      ),
    );
  }
}

/// The up/down stepper button for the start point.
class _StepButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  const _StepButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      child: IconButton.secondary(
        size: ButtonSize.normal,
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
      ),
    );
  }
}

/// The whole song as a bar, with the chosen window highlighted — and, since the owner's
/// 2026-12-12 revision, the CONTROL: dragging anywhere on it slides the window, so the
/// separate horizontal slider underneath was removed.
///
/// Drawn with plain boxes inside a LayoutBuilder rather than a painter: the shape is
/// two rounded rectangles, and this way the window's geometry is exact at any width
/// with no painting code to keep in step with the maths.
class _TimelineBar extends StatelessWidget {
  final int totalMs;
  final int startMs;
  final int lengthMs;

  /// Where the listener is dragging, as a fraction (0..1) of the whole song.
  final ValueChanged<double>? onScrub;

  const _TimelineBar({
    required this.totalMs,
    required this.startMs,
    required this.lengthMs,
    this.onScrub,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const height = 26.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final total = totalMs <= 0 ? 1 : totalMs;
        final left = (startMs / total) * width;
        final windowWidth = (lengthMs / total) * width;

        /// Maps a touch inside the bar to a 0..1 position in the song.
        void scrub(Offset localPosition) {
          if (onScrub == null || width <= 0) return;
          onScrub!((localPosition.dx / width).clamp(0.0, 1.0));
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: onScrub == null
              ? null
              : (details) => scrub(details.localPosition),
          onHorizontalDragStart: onScrub == null
              ? null
              : (details) => scrub(details.localPosition),
          onHorizontalDragUpdate: onScrub == null
              ? null
              : (details) => scrub(details.localPosition),
          child: SizedBox(
            height: height,
            width: width,
            child: Stack(
              children: [
                // The song.
                Container(
                  height: height,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.muted.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: theme.colorScheme.border),
                  ),
                ),
                // The chosen window.
                Positioned(
                  left: left.clamp(0, width),
                  top: 0,
                  bottom: 0,
                  width: windowWidth.clamp(2.0, width),
                  child: Container(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
