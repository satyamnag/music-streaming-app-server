import 'dart:async';

import 'package:just_audio/just_audio.dart' as ja;

/// Auditions ONE 25-30 second window of a remote MP3, so a listener can hear the
/// chunk they picked, adjust it and hear it again BEFORE setting it.
///
/// Owner's round-5 item 25 asks for exactly that loop: "play and adjust again
/// play and adjust again play and adjust". The window is bounded on the client
/// side — playback is stopped at `start + duration` — so the audition can never
/// run past the chunk that is about to become the ringtone.
///
/// ## Why its own player
/// It must not disturb the queue. The app's playback engine is a `just_audio`
/// player holding the listener's playlist (`JustAudioEngine`); seeking that to a
/// ringtone window would destroy the queue and the position. A second, private
/// player is the documented way to play an unrelated sound (`just_audio`'s
/// `AudioPlayer` is designed to be instantiated more than once), and it is
/// disposed with the sheet.
///
/// ## Failure behaviour
/// Nothing throws: a preview that cannot load simply reports `false`, and the
/// sheet keeps working — auditioning is a convenience, never a requirement.
class RingtonePreview {
  ja.AudioPlayer? _player;
  StreamSubscription<Duration>? _positions;
  Timer? _guard;
  int? _endMs;
  VoidCallback? _onStopped;

  /// Whether a window is currently sounding.
  bool get isPlaying => _player?.playing ?? false;

  /// Plays [url] from [startMs] for [durationMs] milliseconds.
  ///
  /// [onStopped] fires once when playback ends — because the window finished,
  /// because [stop] was called, or because it failed to start. The sheet uses it
  /// to put its Play control back.
  ///
  /// Returns false when the file could not be opened (offline, unconfigured CDN,
  /// unsupported container). The caller shows the same message it would for a
  /// failed download.
  Future<bool> play({
    required String url,
    required int startMs,
    required int durationMs,
    VoidCallback? onStopped,
  }) async {
    // Notify is OFF here on purpose: the caller is in the middle of starting a
    // NEW window and has already put its own UI into the "playing" state. Firing
    // the previous window's callback would immediately undo that.
    await stop(notify: false);

    final player = _player ??= ja.AudioPlayer();
    final start = startMs < 0 ? 0 : startMs;
    final length = durationMs <= 0 ? 0 : durationMs;
    if (url.trim().isEmpty || length == 0) return false;

    try {
      await player.setUrl(url);
      await player.seek(Duration(milliseconds: start));
      // `play()` completes when playback STOPS, so it must never be awaited: the
      // window is ended by the position listener and the guard timer below.
      unawaited(player.play());
    } catch (_) {
      return false;
    }

    _endMs = start + length;
    _onStopped = onStopped;

    _positions = player.positionStream.listen((position) {
      final end = _endMs;
      if (end != null && position.inMilliseconds >= end) {
        unawaited(stop());
      }
    });

    // Belt and braces: some streams report no positions at all while buffering,
    // and the audition must still end reasonably close to the window's length.
    _guard = Timer(Duration(milliseconds: length + 750), () => unawaited(stop()));
    return true;
  }

  /// Ends the audition. Idempotent.
  Future<void> stop({bool notify = true}) async {
    _guard?.cancel();
    _guard = null;
    _endMs = null;

    await _positions?.cancel();
    _positions = null;

    final player = _player;
    if (player != null && player.playing) {
      try {
        await player.pause();
      } catch (_) {
        // A player torn down mid-stop is not an error worth surfacing.
      }
    }

    final callback = _onStopped;
    _onStopped = null;
    if (notify) callback?.call();
  }

  /// Releases the private player. Call from the sheet's dispose.
  Future<void> dispose() async {
    await stop(notify: false);
    final player = _player;
    _player = null;
    if (player == null) return;
    try {
      await player.dispose();
    } catch (_) {
      // Disposal is best effort.
    }
  }
}

/// `void Function()` without importing Flutter into a service file.
typedef VoidCallback = void Function();
