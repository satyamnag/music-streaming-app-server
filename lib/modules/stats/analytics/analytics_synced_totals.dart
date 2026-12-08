import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/collections/formatters.dart';
import 'package:sangeet/provider/history/synced_stats.dart';

/// The account's own totals, under the local cards on the My Bhakti screen.
///
/// ## What this adds and what it does not change
/// The four cards above are computed from THIS device's history, so they are
/// correct offline and the moment a song finishes. This card is the server's
/// view of the same listener — every device, every play that was uploaded — and
/// it is the visible half of "the listening data is in the database". It is
/// ADDITIVE: no existing number is replaced, and the card is not drawn at all
/// while the figures are unavailable (no `API_BASE_URL`, signed out, consent off,
/// offline), so an unconfigured build looks exactly as it did before.
///
/// It never shows zeros for missing data: `totalPlays == 0` with a successful
/// response is a real "nothing uploaded yet" and reads that way, while a failed
/// response resolves the provider to null and hides the card.
class AnalyticsSyncedTotals extends HookConsumerWidget {
  const AnalyticsSyncedTotals({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final asyncStats = ref.watch(syncedListeningStatsProvider);
    final stats = asyncStats.asData?.value;
    if (stats == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    const accent = Color(0xFF6B5BD6);
    final dark = theme.brightness == Brightness.dark;
    final foreground =
        dark ? (Color.lerp(accent, Colors.white, 0.34) ?? accent) : accent;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Card(
        filled: true,
        fillColor: accent.withValues(alpha: dark ? 0.14 : 0.07),
        borderColor: accent.withValues(alpha: dark ? 0.30 : 0.18),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        borderRadius: theme.borderRadiusLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.cloud_done_rounded, size: 16, color: foreground),
                const Gap(6),
                Expanded(
                  child: Text(
                    'Your account totals',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.small.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const Gap(8),
            // One wrapping line of compact facts rather than a second grid: this
            // is supporting information, and a second row of four cards would
            // compete with the four headline numbers above it.
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                _Fact(
                  icon: Icons.music_note_rounded,
                  value: compactNumberFormatter.format(stats.totalPlays),
                  label: 'plays',
                  color: foreground,
                ),
                _Fact(
                  icon: Icons.headphones_rounded,
                  // Same decimal-hours presentation as the local card.
                  value: stats.hours.toStringAsFixed(1),
                  label: 'h',
                  color: foreground,
                ),
                _Fact(
                  icon: Icons.library_music_rounded,
                  value: compactNumberFormatter.format(stats.distinctTracks),
                  label: 'songs',
                  color: foreground,
                ),
                _Fact(
                  icon: Icons.event_available_rounded,
                  value: '${stats.activeDays}',
                  label: 'days',
                  color: foreground,
                ),
                if (stats.currentStreak > 0)
                  _Fact(
                    icon: Icons.local_fire_department_rounded,
                    value: '${stats.currentStreak}',
                    label: 'day streak',
                    color: foreground,
                  ),
              ],
            ),
            const Gap(6),
            Text(
              'Synced from your Soulful Bhakti Songs account, across your devices.',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.typography.xSmall.copyWith(
                color: theme.colorScheme.mutedForeground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One compact "icon value unit" fact on the account card.
class _Fact extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;
  final Color color;

  const _Fact({
    required this.icon,
    required this.value,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const Gap(3),
        Text(
          value,
          style: theme.typography.small.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
        const Gap(2),
        Text(
          label,
          style: theme.typography.xSmall.copyWith(
            color: theme.colorScheme.mutedForeground,
          ),
        ),
      ],
    );
  }
}
