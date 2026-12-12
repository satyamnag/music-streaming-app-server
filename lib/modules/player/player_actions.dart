import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shadcn_flutter/shadcn_flutter_extension.dart';

import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/components/dialogs/playlist_add_track_dialog.dart';
import 'package:sangeet/components/downloads/track_download_button.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/modules/player/player_circle_shell.dart';
import 'package:sangeet/modules/player/player_queue.dart';
import 'package:sangeet/modules/player/player_ui_metrics.dart';
import 'package:sangeet/components/adaptive/adaptive_pop_sheet_list.dart';
import 'package:sangeet/components/heart_button/local_heart_button.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/extensions/duration.dart';
import 'package:sangeet/provider/audio_player/audio_player.dart';
import 'package:sangeet/provider/sleep_timer_provider.dart';
import 'package:sangeet/services/share/track_share.dart';

class PlayerActions extends HookConsumerWidget {
  final MainAxisAlignment mainAxisAlignment;
  final bool floatingQueue;
  final bool showQueue;

  /// Whether the share action joins this row.
  ///
  /// Off by default so the compact desktop bottom player keeps its existing set
  /// of controls; the full player turns it on, because item 15 of the owner's
  /// round-5 list puts share on the same line as the other track actions.
  final bool showShare;
  final List<Widget>? extraActions;

  /// Lay this row out on the SAME five equal slots the transport row uses.
  ///
  /// Owner request, 2026-12-09: download must sit under shuffle, timer under
  /// previous, heart under play, add-to-playlist under next and share under
  /// repeat. `spaceEvenly` over children of unequal width cannot do that (it
  /// distributes the gaps, not the centres), so the full player opts into
  /// [PlayerSlotRow] instead. Off by default, so the compact bottom player keeps
  /// exactly the layout it has today.
  final bool alignSlots;

  const PlayerActions({
    this.mainAxisAlignment = MainAxisAlignment.center,
    this.floatingQueue = true,
    this.showQueue = true,
    this.showShare = false,
    this.extraActions,
    this.alignSlots = false,
    super.key,
  });

  @override
  Widget build(BuildContext context, ref) {
    final playlist = ref.watch(audioPlayerProvider);
    final isLocalTrack = playlist.activeTrack is SangeetLocalTrackObject;

    final sleepTimer = ref.watch(sleepTimerProvider);
    final sleepTimerNotifier = ref.watch(sleepTimerProvider.notifier);

    final sleepTimerEntries = useMemoized(
      () => {
        context.l10n.mins(15): const Duration(minutes: 15),
        context.l10n.mins(30): const Duration(minutes: 30),
        context.l10n.hour(1): const Duration(hours: 1),
        context.l10n.hour(2): const Duration(hours: 2),
      },
      [context.l10n],
    );

    final customHoursEnabled =
        sleepTimer == null || sleepTimerEntries.values.contains(sleepTimer);
    // The children are built inside a Builder only so the SAME list can be handed
    // to either layout: the historical Row, or the slot grid the full player asks
    // for. Nothing about how they are built has changed.
    return Builder(builder: (context) {
      final actions = <Widget>[
        if (showQueue)
          Tooltip(
            tooltip: TooltipContainer(child: Text(context.l10n.queue)).call,
            child: PlayerCircleShell(ring: true, 
              child: IconButton.ghost(
                icon: const PlayerGlyph(SangeetIcons.queue),
                enabled: playlist.activeTrack != null,
                onPressed: () {
                  openDrawer(
                    context: context,
                    position: OverlayPosition.right,
                    transformBackdrop: false,
                    draggable: false,
                    surfaceBlur: context.theme.surfaceBlur,
                    surfaceOpacity: 0.7,
                    builder: (context) {
                      return Container(
                        constraints: const BoxConstraints(maxWidth: 800),
                        child: Consumer(
                          builder: (context, ref, _) {
                            final playlist = ref.watch(audioPlayerProvider);
                            final playlistNotifier =
                                ref.read(audioPlayerProvider.notifier);

                            return PlayerQueue.fromAudioPlayerNotifier(
                              floating: true,
                              playlist: playlist,
                              notifier: playlistNotifier,
                            );
                          },
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        // Offline listening, in the slot the "alternative track sources" control
        // used to occupy. Downloading replaces that feature outright: instead of
        // hunting for another copy of the song on a different source, the listener
        // keeps this one on the device and plays it with no network at all.
        if (playlist.activeTrack != null)
          PlayerCircleShell(ring: true, 
            child: TrackDownloadButton(
              track: playlist.activeTrack!,
              size: kPlayerDownloadButtonSize,
              iconSize: kPlayerIconSize,
              onArtwork: false,
            ),
          ),
        // Same disc as its neighbours: the sleep timer keeps its own menu
        // behaviour, and only the paint around it is unified.
        //
        // ORDER (owner's round-5 request, item 15): the second line is
        // download, timer, heart, add-to-playlist, share. The timer therefore sits
        // directly after download, which is why the three blocks that used to
        // precede it are emitted after it below.
        PlayerCircleShell(ring: true, 
          child: AdaptivePopSheetList<Duration>(
            tooltip: context.l10n.sleep_timer,
            offset: Offset(0, -50 * (sleepTimerEntries.values.length + 2)),
            headings: [
              Text(context.l10n.sleep_timer),
            ],
            icon: PlayerGlyph(
              SangeetIcons.timer,
              color: sleepTimer != null ? Colors.red : null,
            ),
            onSelected: (value) {
              if (value == Duration.zero) {
                sleepTimerNotifier.cancelSleepTimer();
              } else {
                sleepTimerNotifier.setSleepTimer(value);
              }
            },
            items: (context) => [
              for (final entry in sleepTimerEntries.entries)
                AdaptiveMenuButton(
                  value: entry.value,
                  enabled: sleepTimer != entry.value,
                  child: Text(entry.key),
                ),
              AdaptiveMenuButton(
                enabled: customHoursEnabled,
                onPressed: (context) async {
                  final currentTime = TimeOfDay.now();
                  final time = await showDialog<TimeOfDay?>(
                    context: context,
                    builder: (context) => HookBuilder(builder: (context) {
                      final timeRef = useRef<TimeOfDay?>(null);
                      return AlertDialog(
                        trailing: IconButton.ghost(
                          size: ButtonSize.xSmall,
                          icon: const Icon(SangeetIcons.close),
                          onPressed: () {
                            Navigator.of(context).pop();
                          },
                        ),
                        title: Text(
                          ShadcnLocalizations.of(context).placeholderTimePicker,
                        ),
                        content: TimePickerDialog(
                          use24HourFormat: false,
                          initialValue: TimeOfDay.fromDateTime(
                            DateTime.now().add(sleepTimer ?? Duration.zero),
                          ),
                          onChanged: (value) => timeRef.value = value,
                        ),
                        actions: [
                          Button.primary(
                            onPressed: () {
                              Navigator.of(context).pop(timeRef.value);
                            },
                            child: Text(context.l10n.save),
                          ),
                        ],
                      );
                    }),
                  );

                  if (time != null) {
                    sleepTimerNotifier.setSleepTimer(
                      Duration(
                        hours: (time.hour - currentTime.hour).abs(),
                        minutes: (time.minute - currentTime.minute).abs(),
                      ),
                    );
                  }
                },
                child: Text(
                  customHoursEnabled
                      ? context.l10n.custom_hours
                      : sleepTimer.format(abbreviated: true),
                ),
              ),
              AdaptiveMenuButton(
                value: Duration.zero,
                enabled: sleepTimer != Duration.zero && sleepTimer != null,
                child: Text(
                  context.l10n.cancel,
                  style: const TextStyle(color: Colors.green),
                ),
              ),
            ],
          ),
        ),
        // The three actions below used to sit above the timer; item 15 puts them
        // after it, so the line reads download, timer, heart, add-to-playlist,
        // share (wallpaper, when an admin uploaded any, follows).
        if (playlist.activeTrack != null && !isLocalTrack)
          PlayerCircleShell(ring: true, 
            child: LocalTrackHeartButton(
              track: playlist.activeTrack!,
              // Same button metric as the transport row, so the like control is
              // the same size as its neighbours instead of ButtonSize.normal.
              size: playerButtonSize,
              // And the same GLYPH size. Without this the heart took its size
              // from the button's own IconTheme and painted about 30 logical
              // pixels tall in a row where every other glyph is 22 - the most
              // visible part of the "icons are not equal" report.
              iconSize: kPlayerIconSize,
            ),
          ),
        if (playlist.activeTrack != null)
          Tooltip(
            tooltip: TooltipContainer(
              child: Text(context.l10n.add_to_playlist),
            ).call,
            child: PlayerCircleShell(ring: true, 
              child: IconButton.ghost(
                enabled: playlist.activeTrack != null,
                icon: const PlayerGlyph(SangeetIcons.playlistAdd),
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (_) => PlaylistAddTrackDialog(
                      tracks: [playlist.activeTrack!],
                      openFromPlaylist: null,
                    ),
                  );
                },
              ),
            ),
          ),
        if (showShare && playlist.activeTrack != null)
          Tooltip(
            tooltip: TooltipContainer(child: Text(context.l10n.share)).call,
            child: PlayerCircleShell(ring: true, 
              child: IconButton.ghost(
                icon: const PlayerGlyph(SangeetIcons.share),
                onPressed: () {
                  // Carries the Play Store listing, so a recipient WITHOUT the
                  // app gets something they can act on. The share anchor is
                  // optional; iPad presents the sheet as a popover and falls back
                  // to a centred rect without one.
                  TrackShare.shareTrack(playlist.activeTrack!);
                },
              ),
            ),
          ),
        // 'Set as Wallpaper' is NOT here any more: it moved onto the cover itself
        // (owner reference, 2026-12-11). Keeping both would give one action two
        // controls on the same screen.
        ...(extraActions ?? [])
      ];

      if (!alignSlots) {
        return Row(mainAxisAlignment: mainAxisAlignment, children: actions);
      }

      // ALIGNED MODE (full player). The five named actions occupy five equal
      // slots, matching the transport row's five, so each icon is centred under
      // its counterpart no matter how wide the widget inside is.
      final grid = actions.take(5).toList();
      final extras = actions.skip(5).toList();

      // A downloaded/offline track has no like control (it is not a catalogue
      // row), so the heart is absent. That would leave four items in five slots
      // and shift every icon after it, so its slot is kept EMPTY instead: the
      // grid positions must not depend on which actions are available.
      if (grid.length == 4 && isLocalTrack) {
        grid.insert(2, const SizedBox.shrink());
      }

      final slots = PlayerSlotRow(children: grid);
      if (extras.isEmpty) return slots;

      // An admin-uploaded wallpaper (none in the current catalogue) and any
      // extra action keep their own space AFTER the grid: they have no transport
      // counterpart to align with, and squeezing them into a sixth slot would
      // misalign the five that do.
      return Row(children: [Expanded(child: slots), ...extras]);
    });
  }
}
