import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/collections/formatters.dart';
import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/components/links/hyper_link.dart';
import 'package:sangeet/extensions/constrains.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/extensions/duration.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/provider/home_tracks/home_tracks.dart';
import 'package:sangeet/provider/server/sourced_track_provider.dart';
import 'package:sangeet/provider/track_info/track_info.dart';

const soulfulBhaktiUrl = "https://www.youtube.com/@SoulfulBhaktiTelugu";

/// The (i) dialog: what is known about the track that is playing.
///
/// ## Where the rows come from
///   * **Title / Duration** — the track itself. Duration is shown in the human
///     form the player already uses (`m:ss`), plus the raw catalogue seconds the
///     admin edits, because the requirement lists "Duration (s)" as one of the
///     fields they own.
///   * **Released / YouTube / Channel / Writer / Composer** — the per-track
///     fields the admin fills in (`server/migrations/059_track_info.sql`),
///     fetched for this one track by [trackInfoProvider].
///   * **Plays** — the global play count, read from the SAME provider the home
///     screen's Top Trending ordering uses ([globalPlayCountsProvider]), so the
///     number on this dialog and the ranking on Home can never disagree.
///   * **Stream URL** — the resolved source, when there is one.
///
/// ## The rule for empty fields
/// A field with no value produces NO ROW. That is what keeps a track the admin
/// has not annotated rendering exactly as it did before these fields existed,
/// instead of showing a table of dashes.
class TrackDetailsDialog extends HookConsumerWidget {
  final SangeetFullTrackObject track;
  const TrackDetailsDialog({
    super.key,
    required this.track,
  });

  @override
  Widget build(BuildContext context, ref) {
    final theme = Theme.of(context);
    final mediaQuery = MediaQuery.of(context);
    final sourcedTrack = ref.read(sourcedTrackProvider(track));
    final info = ref.watch(trackInfoProvider(track.id)).asData?.value;
    final playCounts = ref.watch(globalPlayCountsProvider).asData?.value;

    final sourceInfo = sourcedTrack.asData?.value.info;
    final plays = playCounts?[track.id];

    final rows = <(String, Widget)>[
      (
        context.l10n.title,
        Text(track.name, style: theme.typography.normal),
      ),
      (
        // NOT `context.l10n.duration`: every locale's string for that key is
        // "Duration (s)" (it is the ADMIN field label), so the human-readable
        // row and the raw-seconds row below both read "Duration (s)" on a device
        // - two identical labels, one showing "04:23" and one showing "263".
        // This row is the human duration, so it says exactly that.
        'Duration',
        Text(
          sourceInfo != null
              ? sourceInfo.duration.toHumanReadableString()
              : Duration(milliseconds: track.durationMs)
                  .toHumanReadableString(),
          style: theme.typography.normal,
        ),
      ),
      // The raw catalogue seconds, exactly as the admin edits them. Shown only
      // when the catalogue actually has a value.
      if ((info?.durationSeconds ?? 0) > 0)
        (
          'Duration (s)',
          Text('${info!.durationSeconds}', style: theme.typography.normal),
        ),
      if ((info?.releasedLabel ?? track.album.releaseDate) != null)
        (
          context.l10n.released,
          Text(
            info?.releasedLabel ?? track.album.releaseDate!,
            style: theme.typography.normal,
          ),
        ),
      if ((info?.channelName ?? '').isNotEmpty)
        (
          context.l10n.channel,
          Text(info!.channelName!, style: theme.typography.normal),
        ),
      if ((info?.writer ?? '').isNotEmpty)
        ('Writer', Text(info!.writer!, style: theme.typography.normal)),
      if ((info?.composer ?? '').isNotEmpty)
        ('Composer', Text(info!.composer!, style: theme.typography.normal)),
      if ((info?.youtubeUrl ?? '').isNotEmpty)
        (
          context.l10n.youtube,
          Hyperlink(
            info!.youtubeUrl!,
            info.youtubeUrl!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      if ((plays ?? 0) > 0)
        (
          'Plays',
          Text(
            '${compactNumberFormatter.format(plays!)} plays',
            style: theme.typography.normal,
          ),
        ),
      if (sourcedTrack.asData?.value.url != null)
        (
          context.l10n.streamUrl,
          Hyperlink(
            sourcedTrack.asData!.value.url!,
            sourcedTrack.asData!.value.url!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];

    return AlertDialog(
      surfaceBlur: 0,
      surfaceOpacity: 1,
      title: Row(
        spacing: 8,
        children: [
          const Icon(SangeetIcons.info),
          Text(
            context.l10n.details,
            style: theme.typography.h4,
          ),
        ],
      ),
      content: SizedBox(
        width: mediaQuery.mdAndUp ? double.infinity : 700,
        child: Table(
          columnWidths: const {
            0: FixedTableSize(95),
            1: FixedTableSize(10),
            2: FlexTableSize(),
          },
          theme: const TableTheme(
            backgroundColor: Colors.transparent,
            cellTheme: TableCellTheme(
              backgroundColor: WidgetStatePropertyAll(Colors.transparent),
            ),
          ),
          rowHeights: const {0: FixedTableSize(40)},
          rows: [
            for (final (label, value) in rows)
              TableRow(
                cells: [
                  TableCell(
                    child: Text(label, style: theme.typography.bold),
                  ),
                  const TableCell(child: Text(":")),
                  TableCell(child: value),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
