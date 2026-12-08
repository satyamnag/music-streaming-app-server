import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/collections/formatters.dart';
import 'package:sangeet/provider/history/synced_stats.dart';
import 'package:sangeet/provider/home_tracks/home_tracks.dart';

/// The signed-in listener's OWN listening detail, from the account.
///
/// Owner's round-5 item 20. The cards above are computed from this device's local
/// history; this card is the account's view of the same listener - every device,
/// every uploaded play - so a fresh install or a second phone still shows the real
/// journey instead of an empty one.
///
/// Deliberately ADDITIVE and self-hiding, exactly like [AnalyticsSyncedTotals]:
///
///   * nothing that already works is replaced, so an offline launch or a listener
///     who declined analytics sees the screen exactly as before;
///   * it renders nothing at all when the provider resolves to null (no API base,
///     signed out, consent off, or a failed read), rather than showing a row of
///     zeros that would look like "you have never listened";
///   * "no activity yet" and "could not read it" are therefore different states, and
///     only the first one is ever drawn as text.
class AnalyticsAccountActivity extends HookConsumerWidget {
  const AnalyticsAccountActivity({super.key});

  /// How many days of the account's series are drawn. A month is enough to read at a
  /// glance and keeps the card compact; the full 180-day window still feeds the
  /// totals beside it.
  static const int stripDays = 30;

  /// How many top tracks the card lists. Five fits without scrolling.
  static const int topTrackCount = 5;

  @override
  Widget build(BuildContext context, ref) {
    final detail = ref.watch(accountListeningDetailProvider).asData?.value;
    if (detail == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    const accent = Color(0xFF6B5BD6);
    final dark = theme.brightness == Brightness.dark;
    final foreground =
        dark ? (Color.lerp(accent, Colors.white, 0.34) ?? accent) : accent;

    // Track ids -> names, from the live catalogue, so the card shows titles rather
    // than uuids. Missing ids (a track removed from the catalogue) are skipped.
    final catalog = ref.watch(homeTracksProvider).asData?.value ?? const [];
    final namesById = {for (final t in catalog) t.id: t.name};

    final days = detail.daily.length <= stripDays
        ? detail.daily
        : detail.daily.sublist(detail.daily.length - stripDays);
    final highest = days.fold<int>(0, (m, d) => d.plays > m ? d.plays : m);

    final top = <({String title, int plays})>[
      for (final row in detail.topTracks)
        if (namesById[row.trackId] != null)
          (title: namesById[row.trackId]!, plays: row.plays),
    ].take(topTrackCount).toList();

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
                Icon(Icons.insights_rounded, size: 16, color: foreground),
                const Gap(6),
                Expanded(
                  child: Text(
                    'Your account activity',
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
            Text(
              '${compactNumberFormatter.format(detail.totalPlays)} plays · '
              '${durationFromSeconds(detail.totalSeconds)} · '
              '${detail.activeDays} active '
              '${detail.activeDays == 1 ? 'day' : 'days'} · '
              '${detail.distinctTracks} '
              '${detail.distinctTracks == 1 ? 'song' : 'songs'}',
              style: theme.typography.small.copyWith(
                color: theme.colorScheme.mutedForeground,
              ),
            ),
            if (days.isEmpty) ...[
              const Gap(8),
              Text(
                'No plays uploaded from this account yet.',
                style: theme.typography.small.copyWith(
                  color: theme.colorScheme.mutedForeground,
                ),
              ),
            ] else ...[
              const Gap(12),
              // A compact bar strip: one bar per day, height proportional to the
              // day's plays. Nothing interactive, so it cannot compete with the
              // chart above.
              SizedBox(
                height: 44,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final day in days)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 1),
                          child: Container(
                            height: highest == 0
                                ? 2
                                : (6 + (38 * (day.plays / highest))).clamp(2, 44),
                            decoration: BoxDecoration(
                              color: accent.withValues(
                                alpha: day.plays == 0 ? 0.18 : 0.55,
                              ),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (top.isNotEmpty) ...[
              const Gap(12),
              for (final row in top)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          row.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.typography.small,
                        ),
                      ),
                      const Gap(8),
                      Text(
                        '${compactNumberFormatter.format(row.plays)} plays',
                        style: theme.typography.small.copyWith(
                          color: theme.colorScheme.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Formats a whole number of seconds as "1h 12m" / "12m" / "43s".
///
/// Local to this card on purpose: the app's other duration formatters show a
/// clock-style "1:12:00", and this card reads as a sentence ("plays · 1h 12m ·
/// 7 active days"), so it needs the prose form rather than the player's.
String durationFromSeconds(int seconds) {
  if (seconds <= 0) return '0m';
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  if (hours > 0) return '${hours}h ${minutes}m';
  if (minutes > 0) return '${minutes}m';
  return '${seconds}s';
}
