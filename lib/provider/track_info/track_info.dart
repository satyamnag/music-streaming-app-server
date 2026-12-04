import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:sangeet/provider/server/server.dart';
import 'package:sangeet/services/audio_player/audio_player.dart';
import 'package:sangeet/services/dio/dio.dart';

/// The admin-authored facts about one track, as the (i) dialog shows them.
///
/// Everything is nullable on purpose: an empty field is an ABSENT row, never an
/// empty one, so a track the admin has not annotated renders exactly as it did
/// before this feature existed.
class TrackInfo {
  /// The catalogue title. Shown for completeness — the dialog already has the
  /// track's own name, but the requirement lists Title as one of the fields the
  /// admin owns.
  final String? title;

  /// Duration in SECONDS, exactly as stored and as the admin edits it
  /// ("Duration (s)").
  final int? durationSeconds;

  /// When the track was released. Free text, because that is what the admin
  /// types ("12 March 2025", "2024").
  final String? releasedOn;

  /// The track's own YouTube link.
  final String? youtubeUrl;

  /// The channel that published it.
  final String? channelName;

  /// The writer credit.
  final String? writer;

  /// The composer credit.
  final String? composer;

  /// The row's `created_at`, used as "Released" when [releasedOn] is empty —
  /// the behaviour this dialog had before the field existed.
  final String? createdAt;

  const TrackInfo({
    this.title,
    this.durationSeconds,
    this.releasedOn,
    this.youtubeUrl,
    this.channelName,
    this.writer,
    this.composer,
    this.createdAt,
  });

  /// The date label the dialog should show, or null for none.
  String? get releasedLabel {
    final explicit = releasedOn;
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final created = createdAt;
    if (created == null || created.isEmpty) return null;
    // `created_at` arrives as an ISO timestamp; the dialog always showed the
    // date part, so keep exactly that.
    return created.length >= 10 ? created.substring(0, 10) : created;
  }

  static String? _text(Object? value) {
    final s = value?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  static TrackInfo? fromJson(Object? json) {
    if (json is! Map) return null;
    final duration = json['durationSeconds'];
    return TrackInfo(
      title: _text(json['title']),
      durationSeconds: duration is num ? duration.toInt() : null,
      releasedOn: _text(json['releasedOn']),
      youtubeUrl: _text(json['youtubeUrl']),
      channelName: _text(json['channelName']),
      writer: _text(json['writer']),
      composer: _text(json['composer']),
      createdAt: _text(json['createdAt']),
    );
  }
}

/// One track's [TrackInfo], fetched on demand from the in-app server.
///
/// `autoDispose` so a dialog that is closed and forgotten releases its row;
/// reopening the same track costs one small request, which is the same trade the
/// lyrics screen makes.
final trackInfoProvider =
    FutureProvider.autoDispose.family<TrackInfo?, String>((ref, trackId) async {
  if (trackId.isEmpty) return null;
  try {
    await ref.watch(serverProvider.future);
    await SangeetMedia.ensurePortReady();
    final response = await globalDio.get(
      'http://127.0.0.1:${SangeetMedia.serverPort}/supabase/track-info/$trackId',
      options: Options(
        validateStatus: (status) => status != null && status < 500,
        headers: {'accept': 'application/json'},
      ),
    );
    if (response.statusCode != 200) return null;
    return TrackInfo.fromJson(response.data);
  } catch (_) {
    // The dialog must still open (with the rows it already had) when this
    // request fails; a missing extra row is not an error worth surfacing.
    return null;
  }
});
