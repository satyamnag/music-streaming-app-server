import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/provider/home_tracks/home_tracks.dart';
import 'package:sangeet/services/content_language/content_language_sync.dart';
import 'package:sangeet/services/kv_store/kv_store.dart';

/// Which catalogue language the CONTENT is limited to, or null for all of them.
///
/// ## Not the same thing as the app's language
/// The app already has a UI language (Settings → Language & Country, stored in the
/// Drift preferences table as `locale`). This is the **content** language: which
/// tracks the home screen shows. They are deliberately separate, because a
/// listener may read the app in English and want only Telugu bhajans.
///
/// ## Why SharedPreferences and not a preferences-table column
/// One nullable string does not justify a Drift schema version bump, a migration
/// step, regenerated `database.g.dart` AND a new `drift_schemas` snapshot - which
/// the release workflow verifies. `kv_store.dart` already sets this precedent for
/// `analyticsConsent` ("adding a column to preferences_table would need a schema
/// migration for a single boolean"), and the value is readable synchronously at
/// startup, before the database opens.
///
/// ## Defaults are the SAFE direction
/// Unset means "all languages", which is exactly today's behaviour. Nothing
/// filters until a listener chooses, so shipping this changes no existing screen.
class ContentLanguageNotifier extends Notifier<String?> {
  @override
  String? build() => KVStoreService.contentLanguage;

  /// Applies a choice. [language] null/blank means "all languages".
  ///
  /// Writes the preference first and then the state, so a failed write cannot
  /// leave the UI claiming a filter that is not stored.
  ///
  /// [pushToAccount] mirrors the choice to the listener's ACCOUNT
  /// (`user_profiles.content_language`) when they are signed in. It is best
  /// effort: the local value stays authoritative for this device, so an offline
  /// or failed write only means another device will not see the choice until the
  /// next successful save. Pass false when the value came FROM the account, so
  /// restoring a stored preference does not echo straight back to the server.
  Future<void> select(String? language, {bool pushToAccount = true}) async {
    final cleaned = (language ?? '').trim();
    final value = cleaned.isEmpty ? null : cleaned;
    await KVStoreService.setContentLanguage(value);
    await KVStoreService.setContentLanguageDecided(true);
    state = value;

    if (pushToAccount) {
      unawaited(ContentLanguageSync.instance.save(value));
    }
  }

  /// True once the listener has answered the first-run prompt (either way).
  bool get decided => KVStoreService.contentLanguageDecided;
}

final contentLanguageProvider =
    NotifierProvider<ContentLanguageNotifier, String?>(
        ContentLanguageNotifier.new);

/// Whether the first-run prompt has been answered.
///
/// A provider rather than a direct read so the prompt disappears the moment a
/// choice is made, without rebuilding the whole screen.
final contentLanguageDecidedProvider = StateProvider<bool>(
  (ref) => KVStoreService.contentLanguageDecided,
);

/// The catalogue language of [track], or null when it has none.
///
/// `language` is defined on `SangeetFullTrackObject`, not on the base union type
/// (`SangeetTrackObject`), so it has to be read through a type check. A local file
/// carries no catalogue language and therefore counts as "no language".
String? contentLanguageOf(SangeetTrackObject track) =>
    track is SangeetFullTrackObject ? track.language : null;

/// Limits [tracks] to [language], case- and whitespace-insensitively.
///
/// Pure, so the rule is unit-tested without a database or a widget.
///
/// ## The fallback is the important part
/// An EMPTY result returns the unfiltered list. A stored language that no longer
/// exists in the catalogue (renamed by an admin, a track removed, a fresh install
/// restoring an old preference) would otherwise leave the home screen blank - which
/// reads as a broken app, not as an empty filter. Showing everything is the safe
/// degradation, and the Settings row still displays what is stored so it can be
/// corrected.
List<T> filterTracksByContentLanguage<T extends SangeetTrackObject>(
  List<T> tracks,
  String? language,
) {
  final wanted = (language ?? '').trim().toLowerCase();
  if (wanted.isEmpty) return tracks;
  final filtered = tracks
      .where((track) =>
          (contentLanguageOf(track) ?? '').trim().toLowerCase() == wanted)
      .toList(growable: false);
  return filtered.isEmpty ? tracks : filtered;
}

/// The catalogue's distinct languages, for the picker and the Settings row.
///
/// Derived from the catalogue rather than hardcoded: the admin can add Hindi or
/// Tamil tomorrow and the picker gains the option with no client change. Ordered
/// so the biggest catalogue comes first, then alphabetically, which puts the
/// language most listeners want at the top of the list.
final availableContentLanguagesProvider =
    FutureProvider<List<String>>((ref) async {
  final tracks = await ref.watch(homeTracksProvider.future);
  final counts = <String, int>{};
  for (final track in tracks) {
    final language = (contentLanguageOf(track) ?? '').trim();
    if (language.isEmpty) continue;
    counts[language] = (counts[language] ?? 0) + 1;
  }
  final languages = counts.keys.toList()
    ..sort((a, b) {
      final byCount = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
      return byCount != 0
          ? byCount
          : a.toLowerCase().compareTo(b.toLowerCase());
    });
  return languages;
});
