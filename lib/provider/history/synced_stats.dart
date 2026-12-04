import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:sangeet/services/sync/user_data_sync.dart';

/// The listener's listening totals as the SERVER knows them, for the My Bhakti
/// screen.
///
/// ## Why this exists next to the local numbers
/// Everything else on that screen is computed from the device's own playback
/// history (`listening_activity.dart`), which is correct and works offline but
/// only ever describes THIS phone. The `/api/me/stats` aggregate is the same
/// listener's totals across every device they have listened on, so the screen
/// can show both without either one pretending to be the other.
///
/// It resolves to null — and the card is hidden — whenever the figure cannot be
/// trusted or fetched:
///
///  * the build has no `API_BASE_URL` (every build before the owner configured
///    it), or
///  * the listener is signed out, or
///  * the listener has not consented (the endpoint answers 403), or
///  * the request simply failed (offline).
///
/// Showing a zero instead would read as "you have never listened", which is a
/// lie; null hides the card, which is the truth.
class SyncedListeningStats {
  final int totalPlays;
  final int totalSeconds;
  final int distinctTracks;
  final int activeDays;
  final int currentStreak;
  final DateTime? lastPlayedAt;

  const SyncedListeningStats({
    required this.totalPlays,
    required this.totalSeconds,
    required this.distinctTracks,
    required this.activeDays,
    required this.currentStreak,
    this.lastPlayedAt,
  });

  /// Listening time in decimal hours, from the recorded SECONDS.
  ///
  /// One decimal place, like the local card (`decimalHours` works in minutes and
  /// this works in seconds, so both land on the same presentation).
  double get hours => totalSeconds / 3600;

  static int _int(Object? value) => switch (value) {
        num n => n.toInt(),
        String s => int.tryParse(s) ?? 0,
        _ => 0,
      };

  static SyncedListeningStats? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final rawLast = json['lastPlayedAt']?.toString();
    return SyncedListeningStats(
      totalPlays: _int(json['totalPlays']),
      totalSeconds: _int(json['totalSeconds']),
      distinctTracks: _int(json['distinctTracks']),
      activeDays: _int(json['activeDays']),
      currentStreak: _int(json['currentStreak']),
      lastPlayedAt: rawLast == null ? null : DateTime.tryParse(rawLast),
    );
  }
}

/// The account's listening totals, or null when unavailable.
///
/// Gated on the same consent switch the rest of the sync uses, so a listener who
/// never opted in issues no request at all.
///
/// ## Why it also watches a consent tick
/// This provider is created the first time the My Bhakti screen is built. If the
/// listener had NOT consented at that moment it resolves to null and the card is
/// hidden - correctly. But consent can be granted later, on the Settings screen,
/// and a plain `FutureProvider` keeps its resolved value: on a device the card
/// only appeared after restarting the app. [analyticsConsentTickProvider] is
/// incremented by the privacy switch, so turning consent on re-runs this provider
/// and the card appears without a restart (and turning it off removes it).
final analyticsConsentTickProvider = StateProvider<int>((ref) => 0);

final syncedListeningStatsProvider =
    FutureProvider<SyncedListeningStats?>((ref) async {
  // Rebuild whenever the consent decision changes.
  ref.watch(analyticsConsentTickProvider);
  if (!UserDataSync.instance.isConfigured) return null;
  if (!UserDataSync.instance.hasConsent) return null;
  final json = await UserDataSync.instance.myStats();
  return SyncedListeningStats.fromJson(json);
});
