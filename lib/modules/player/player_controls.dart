import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:sangeet/services/audio_player/playlist_mode.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/collections/intents.dart';
import 'package:sangeet/extensions/constrains.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/extensions/duration.dart';
import 'package:sangeet/modules/player/player_circle_shell.dart';
import 'package:sangeet/modules/player/player_ui_metrics.dart';
import 'package:sangeet/modules/player/use_progress.dart';
import 'package:sangeet/provider/audio_player/audio_player.dart';
import 'package:sangeet/provider/audio_player/querying_track_info.dart';
import 'package:sangeet/services/audio_player/audio_player.dart';

class PlayerControls extends HookConsumerWidget {
  final PaletteGenerator? palette;
  final bool compact;

  /// Lay the transport row out on five equal slots ([PlayerSlotRow]).
  ///
  /// Owner request, 2026-12-09: this row is the reference the action row has to
  /// sit under, and `spaceEvenly` cannot put the two rows on the same centres
  /// because the primary play button is wider than the skip icons. The full
  /// player turns this on so both rows share one grid; off by default keeps the
  /// compact bottom player and the desktop mini-lyrics player exactly as they are
  /// today.
  final bool alignSlots;

  const PlayerControls({
    this.palette,
    this.compact = false,
    this.alignSlots = false,
    super.key,
  });

  static FocusNode focusNode = FocusNode();

  @override
  Widget build(BuildContext context, ref) {
    final shortcuts = useMemoized(
        () => {
              const SingleActivator(LogicalKeyboardKey.arrowRight):
                  SeekIntent(ref, true),
              const SingleActivator(LogicalKeyboardKey.arrowLeft):
                  SeekIntent(ref, false),
            },
        [ref]);
    final actions = useMemoized(
        () => {
              SeekIntent: SeekAction(),
            },
        []);
    final isFetchingActiveTrack = ref.watch(queryingTrackInfoProvider);

    final playing =
        useStream(audioPlayer.playingStream).data ?? audioPlayer.isPlaying;
    final theme = Theme.of(context);

    final buttonSize = playerButtonSize;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () {
        if (focusNode.canRequestFocus) {
          focusNode.requestFocus();
        }
      },
      child: FocusableActionDetector(
        focusNode: focusNode,
        shortcuts: shortcuts,
        actions: actions,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Column(
            children: [
              if (!compact)
                HookBuilder(
                  builder: (context) {
                    final mediaQuery = MediaQuery.sizeOf(context);

                    final (
                      :bufferProgress,
                      :duration,
                      :position,
                      :progressStatic
                    ) = useProgress(ref);

                    return Column(
                      children: [
                        Tooltip(
                          tooltip: TooltipContainer(
                            child: Text(context.l10n.slide_to_seek),
                          ).call,
                          child: SizedBox(
                            width: mediaQuery.xlAndUp ? 600 : 500,
                            child: Slider(
                              hintValue: SliderValue.single(bufferProgress),
                              // Feed the thumb ONLY from the position stream.
                              // onChanged deliberately does not write local
                              // state: writing it would mirror the stream value
                              // back, so shadcn's slider would suppress the
                              // onChangeEnd seek (value == widget.value).
                              // The thumb still follows the finger while
                              // dragging and the seek fires on release.
                              value: SliderValue.single(
                                progressStatic.toDouble(),
                              ),
                              onChanged: isFetchingActiveTrack ? null : (v) {},
                              onChangeEnd: (value) async {
                                // Only seek once a valid duration is known;
                                // otherwise a drag would target 0:00.
                                if (duration.inSeconds <= 0) return;
                                await audioPlayer.seek(
                                  Duration(
                                    seconds: (value.value * duration.inSeconds)
                                        .toInt(),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8.0,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                position.toHumanReadableString(),
                                style: theme.typography.xSmall,
                              ),
                              Text(
                                duration.toHumanReadableString(),
                                style: theme.typography.xSmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              // The transport controls, built ONCE and then laid out by whichever
              // row the caller asked for: the historical `spaceEvenly` Row, or the
              // five-slot grid the full player shares with its action row.
              Builder(builder: (context) {
                final transport = <Widget>[
                  Consumer(builder: (context, ref, _) {
                    final shuffled = ref
                        .watch(audioPlayerProvider.select((s) => s.shuffled));
                    return Tooltip(
                      tooltip: TooltipContainer(
                        child: Text(
                          shuffled
                              ? context.l10n.unshuffle_playlist
                              : context.l10n.shuffle_playlist,
                        ),
                      ).call,
                      child: PlayerCircleShell(ring: true, 
                        child: IconButton(
                          size: buttonSize,
                          icon: PlayerGlyph(
                            SangeetIcons.shuffle,
                            color: shuffled ? theme.colorScheme.primary : null,
                          ),
                          variance: ButtonVariance.ghost,
                          onPressed: isFetchingActiveTrack
                              ? null
                              : () {
                                  if (shuffled) {
                                    audioPlayer.setShuffle(false);
                                  } else {
                                    audioPlayer.setShuffle(true);
                                  }
                                },
                        ),
                      ),
                    );
                  }),
                  Tooltip(
                    tooltip: TooltipContainer(
                      child: Text(context.l10n.previous_track),
                    ).call,
                    child: PlayerCircleShell(ring: true, 
                      child: IconButton.ghost(
                        size: buttonSize,
                        enabled: !isFetchingActiveTrack,
                        icon: const PlayerGlyph(SangeetIcons.skipBack),
                        onPressed: audioPlayer.skipToPrevious,
                      ),
                    ),
                  ),
                  Tooltip(
                    tooltip: TooltipContainer(
                      child: Text(
                        playing
                            ? context.l10n.pause_playback
                            : context.l10n.resume_playback,
                      ),
                    ).call,
                    child: IconButton.primary(
                      size: buttonSize,
                      shape: ButtonShape.circle,
                      icon: isFetchingActiveTrack
                          ? const SizedBox.square(
                              dimension: kPlayerIconSize,
                              child: CircularProgressIndicator(),
                            )
                          : PlayerGlyph(
                              playing ? SangeetIcons.pause : SangeetIcons.play,
                            ),
                      onPressed: isFetchingActiveTrack
                          ? null
                          : Actions.handler<PlayPauseIntent>(
                              context,
                              PlayPauseIntent(ref),
                            ),
                    ),
                  ),
                  Tooltip(
                    tooltip:
                        TooltipContainer(child: Text(context.l10n.next_track))
                            .call,
                    child: PlayerCircleShell(ring: true, 
                      child: IconButton.ghost(
                        size: buttonSize,
                        icon: const PlayerGlyph(SangeetIcons.skipForward),
                        onPressed: isFetchingActiveTrack
                            ? null
                            : audioPlayer.skipToNext,
                      ),
                    ),
                  ),
                  Consumer(builder: (context, ref, _) {
                    final loopMode = ref
                        .watch(audioPlayerProvider.select((s) => s.loopMode));

                    return Tooltip(
                      tooltip: TooltipContainer(
                        child: Text(
                          loopMode == PlaylistMode.single
                              ? context.l10n.loop_track
                              : loopMode == PlaylistMode.loop
                                  ? context.l10n.repeat_playlist
                                  : "",
                        ),
                      ).call,
                      child: PlayerCircleShell(ring: true, 
                        child: IconButton(
                          size: buttonSize,
                          icon: PlayerGlyph(
                            loopMode == PlaylistMode.single
                                ? SangeetIcons.repeatOne
                                : SangeetIcons.repeat,
                            color: loopMode != PlaylistMode.none
                                ? theme.colorScheme.primary
                                : null,
                          ),
                          // Always ghost: the shell is the disc now, so the
                          // active state is carried by the glyph's colour alone
                          // instead of a second background layer.
                          variance: ButtonVariance.ghost,
                          onPressed: isFetchingActiveTrack
                              ? null
                              : () async {
                                  await audioPlayer.setLoopMode(
                                    switch (loopMode) {
                                      PlaylistMode.loop => PlaylistMode.single,
                                      PlaylistMode.single => PlaylistMode.none,
                                      PlaylistMode.none => PlaylistMode.loop,
                                    },
                                  );
                                },
                        ),
                      ),
                    );
                  }),
                ];

                if (!alignSlots) {
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: transport,
                  );
                }
                return PlayerSlotRow(children: transport);
              }),
            ],
          ),
        ),
      ),
    );
  }
}
