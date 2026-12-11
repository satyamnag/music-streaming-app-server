import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:sangeet/services/audio_player/audio_player.dart';
import 'package:sangeet/services/dio/dio.dart';

/// The ringtone files one track can carry, as Supabase holds them.
///
/// ## Why there are two
/// Owner's round-5 item 25 asks for a custom ringtone to be cut from ANY 25-30
/// second window of the WHOLE song, with a play/adjust loop. The app cuts clips
/// by walking MPEG frame headers (`mp3_frames.dart`) and the streamed original is
/// `.opus`, so window selection needs a full-length MP3 on the catalogue. That is
/// [`source`] — the optional column added by migration 066.
///
/// [`clip`] is the short, ready-made ringtone MP3 that predates it (migration
/// 019). It is still what "Use available ringtone" sets, unchanged.
///
/// Both are R2 object keys, not URLs; `r2StreamUrl` turns one into a URL.
class RingtoneSources {
  /// The short ready-made ringtone MP3 (`tracks.ringtone_storage_path`).
  final String? clip;

  /// The optional FULL-LENGTH MP3 (`tracks.ringtone_source_storage_path`,
  /// migration 066). Null on every track the admin has not given one.
  final String? source;

  const RingtoneSources({this.clip, this.source});

  /// No ringtone files at all: the action is hidden, exactly as before.
  static const RingtoneSources empty = RingtoneSources();

  bool get isEmpty => clip == null && source == null;

  /// The file a 25-30 s window may be cut from.
  ///
  /// The full-length source when the admin uploaded one, otherwise the short
  /// clip — which is precisely the behaviour before item 25, so a catalogue that
  /// has not been given any full-length sources behaves exactly as it did.
  String? get windowPath => source ?? clip;

  /// Parses `{clip: <key|null>, source: <key|null>}`. Anything unrecognised is
  /// treated as absent rather than thrown: a malformed reply must never break
  /// the ringtone sheet.
  static RingtoneSources fromJson(Object? json) {
    if (json is! Map) return empty;
    return RingtoneSources(
      clip: _key(json['clip']),
      source: _key(json['source']),
    );
  }

  static String? _key(Object? value) {
    final s = value?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }
}

/// Lets tests supply the two keys without an on-device server.
@visibleForTesting
Future<RingtoneSources> Function(String trackId)? ringtoneSourcesLoaderOverride;

/// Fetches the ringtone object keys for [trackId] from the app's own server.
///
/// Deliberately fetched when the sheet opens rather than carried on every track
/// object: exactly one screen reads it (the endpoint's own doc comment says the
/// same), and a failed fetch is not an error — the caller falls back to the
/// `ringtone_storage_path` it already has on the track.
///
/// Never throws and is bounded: an unready local server (or a slow one) returns
/// [RingtoneSources.empty] rather than holding the sheet open.
Future<RingtoneSources> fetchRingtoneSources(String trackId) async {
  // Input validation first, so it holds with or without a test override: a track
  // with no id has no rows to ask about.
  final id = trackId.trim();
  if (id.isEmpty) return RingtoneSources.empty;

  final override = ringtoneSourcesLoaderOverride;
  if (override != null) return override(id);

  try {
    // Bounded: `ensurePortReady` never completes if the local server could not
    // bind, and the sheet must still open (with the short clip) in that case.
    await SangeetMedia.ensurePortReady().timeout(const Duration(seconds: 5));
    if (SangeetMedia.serverPort == 0) return RingtoneSources.empty;

    final response = await globalDio.get<Object?>(
      'http://127.0.0.1:${SangeetMedia.serverPort}/supabase/ringtone-sources/$id',
      options: Options(
        validateStatus: (status) => status != null && status < 500,
        headers: {'accept': 'application/json'},
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
    if (response.statusCode != 200) return RingtoneSources.empty;
    return RingtoneSources.fromJson(response.data);
  } catch (_) {
    // A missing row, a stopped server or a malformed body all mean the same
    // thing here: no extra information, keep the behaviour that already worked.
    return RingtoneSources.empty;
  }
}

/// Whether the SERVER says a ringtone can be made for a track.
///
/// ## Why this exists as well as the model field
/// The track object in hand is not always fresh enough to answer. The playback queue
/// is persisted as JSON, so a queue RESTORED from a build that predates
/// `ringtoneSourceStoragePath` carries tracks whose field is null - which left "Add
/// Ringtone" disabled for a track that really does have a full-length source (found on
/// the device, 2026-12-11, for `Andala Hamsapai`: no short clip, a valid source, and a
/// greyed action).
///
/// The button therefore falls back to this one request whenever the model carries no
/// key of its own. It is the same endpoint the builder already uses, cached by the
/// server, bounded, and false on any failure - so a failure leaves the action disabled
/// exactly as before rather than promising a ringtone it cannot make.
final ringtoneServerAvailabilityProvider =
    FutureProvider.family<bool, String>((ref, trackId) async {
  final sources = await fetchRingtoneSources(trackId);
  return sources.source != null;
});
