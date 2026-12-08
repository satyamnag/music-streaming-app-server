import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/collections/formatters.dart';
import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/components/links/hyper_link.dart';
import 'package:sangeet/extensions/constrains.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/provider/home_tracks/home_tracks.dart';
import 'package:sangeet/provider/track_info/track_info.dart';

const soulfulBhaktiUrl = "https://www.youtube.com/@SoulfulBhaktiTelugu";

/// The (i) dialog: what is known about the track that is playing.
///
/// ## Where the rows come from (owner's round-5 item 14)
/// Every value below is a DATABASE value. The dialog does not invent, derive or
/// re-stamp anything:
///   * **Title** — the catalogue title when the admin set one, else the track's
///     own name.
///   * **Duration (m) / Duration (s)** — the same stored duration in the two forms
///     the admin form and the requirement name; minutes and total seconds.
///   * **Released date / Released time** — `released_on` when the admin typed one,
///     otherwise the row's `created_at` date, and the `created_at` timestamp for
///     the time. Nothing is "updated" by the app: if the database has no value the
///     row is absent, exactly like every other field.
///   * **YouTube / Channel / Writer / Composer** — the per-track fields the admin
///     fills in (`server/migrations/059_track_info.sql`), fetched for this one
///     track by [trackInfoProvider].
///   * **Play Count** — the global play count, read from the SAME provider the home
///     screen's Top Trending ordering uses ([globalPlayCountsProvider]), so the
///     number here and the ranking on Home can never disagree.
///
/// **Stream URL is deliberately NOT shown** — the owner asked for it to be removed
/// entirely; an internal source URL is not something a listener needs, and it
/// exposes infrastructure for no benefit.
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
    final info = ref.watch(trackInfoProvider(track.id)).asData?.value;
    final playCounts = ref.watch(globalPlayCountsProvider).asData?.value;

    final plays = playCounts?[track.id];

    // One duration, two presentations. The catalogue stores seconds; the admin
    // form edits seconds. Minutes are arithmetic on that stored value, not a
    // second source of truth.
    final totalSeconds =
        info?.durationSeconds ?? (track.durationMs > 0 ? track.durationMs ~/ 1000 : 0);
    final wholeMinutes = totalSeconds ~/ 60;

    final rows = <(String, Widget)>[
      (
        context.l10n.title,
        Text(info?.title ?? track.name, style: theme.typography.normal),
      ),
      if (totalSeconds > 0)
        (
          'Duration (m)',
          Text('$wholeMinutes', style: theme.typography.normal),
        ),
      if (totalSeconds > 0)
        (
          'Duration (s)',
          Text('$totalSeconds', style: theme.typography.normal),
        ),
      if (info?.releasedDateLabel != null)
        (
          'Released date',
          Text(info!.releasedDateLabel!, style: theme.typography.normal),
        ),
      if (info?.releasedTimeLabel != null)
        (
          'Released time',
          Text(info!.releasedTimeLabel!, style: theme.typography.normal),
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
          'Play Count',
          Text(
            '${compactNumberFormatter.format(plays!)} plays',
            style: theme.typography.normal,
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
