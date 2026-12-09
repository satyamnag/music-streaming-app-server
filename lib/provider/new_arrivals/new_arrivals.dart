import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:sangeet/services/audio_player/audio_player.dart';
import 'package:sangeet/services/dio/dio.dart';

/// Which items are "new" - published within [newWindow] (48 hours) - as id sets.
///
/// The app draws its NEW pennant (`components/badges/new_badge.dart`) on carousel
/// banners, deity chips, album cards and track cards. Rather than give every
/// catalogue model a date field (the track model is freezed, so that means
/// regenerating two large generated files), the app's own server answers "which ids
/// are new" once, in one small payload, and the widgets ask this object.
///
/// Everything is a SET because the widgets test membership on every rebuild.
class NewArrivals {
  /// How long an item counts as new. Owner's requirement: 48 hours from the
  /// published date. One constant, so the server (which does the filtering) and any
  /// client-side check cannot disagree.
  static const Duration newWindow = Duration(hours: 48);

  final Set<String> trackIds;
  final Set<String> albumIds;
  final Set<String> featuredIds;
  final Set<String> specialIds;

  const NewArrivals({
    this.trackIds = const {},
    this.albumIds = const {},
    this.featuredIds = const {},
    this.specialIds = const {},
  });

  /// Nothing is new: every surface renders without a badge.
  static const NewArrivals empty = NewArrivals();

  bool get isEmpty =>
      trackIds.isEmpty &&
      albumIds.isEmpty &&
      featuredIds.isEmpty &&
      specialIds.isEmpty;

  bool isNewTrack(String? id) => id != null && trackIds.contains(id);
  bool isNewAlbum(String? id) => id != null && albumIds.contains(id);
  bool isNewFeatured(String? id) => id != null && featuredIds.contains(id);
  bool isNewSpecial(String? id) => id != null && specialIds.contains(id);

  /// Parses the `/supabase/new-arrivals` body.
  ///
  /// Pure and deliberately forgiving: a malformed or empty body means "nothing is
  /// new", which renders exactly as an older catalogue would - badges simply absent -
  /// rather than as a broken home screen.
  static NewArrivals parse(Object? body) {
    if (body is! Map) return empty;
    Set<String> ids(Object? raw) {
      if (raw is! List) return const <String>{};
      final out = <String>{};
      for (final item in raw) {
        final id = item?.toString().trim() ?? '';
        if (id.isNotEmpty) out.add(id);
        // A catalogue has dozens of items, not thousands; this only stops a
        // runaway payload from allocating without bound.
        if (out.length >= 2000) break;
      }
      return out;
    }

    return NewArrivals(
      trackIds: ids(body['trackIds']),
      albumIds: ids(body['albumIds']),
      featuredIds: ids(body['featuredIds']),
      specialIds: ids(body['specialIds']),
    );
  }

  /// True when [createdAt] (an ISO-8601 timestamp) is inside the new window as of
  /// [now]. Exposed for tests and for any future surface that has the date to hand.
  static bool isWithinWindow(String? createdAt, DateTime now) {
    final parsed = DateTime.tryParse(createdAt ?? '');
    if (parsed == null) return false;
    final age = now.toUtc().difference(parsed.toUtc());
    // A timestamp in the future (clock skew between the device and Supabase) is
    // treated as new rather than as an error.
    return age <= newWindow;
  }
}

/// The NEW id sets, read through the app's own server.
///
/// Empty on any failure - an unreachable server, a missing table, a malformed body -
/// which is indistinguishable from "nothing was published recently" and is the safe
/// render for both.
final newArrivalsProvider = FutureProvider<NewArrivals>((ref) async {
  try {
    await SangeetMedia.ensurePortReady();
    final response = await globalDio.get(
      'http://127.0.0.1:${SangeetMedia.serverPort}/supabase/new-arrivals',
      options: Options(
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    if (response.statusCode != 200) return NewArrivals.empty;
    return NewArrivals.parse(response.data);
  } catch (_) {
    return NewArrivals.empty;
  }
});

/// Convenience for widget code: the current sets, or [NewArrivals.empty] while the
/// first load is still in flight. Badges appear when it resolves rather than the
/// surface waiting on them.
final newArrivalsValueProvider = Provider<NewArrivals>((ref) {
  return ref.watch(newArrivalsProvider).asData?.value ?? NewArrivals.empty;
});
