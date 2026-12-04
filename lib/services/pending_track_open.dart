/// A one-shot request to open a track in the FULL-SCREEN player.
///
/// ## Why this is not a route
/// The full-screen player is not an `AutoRoute` — it is the `SlidingUpPanel`
/// that `PlayerOverlay` builds inside the root page, so "open the player" means
/// "start the track and open the panel". Two entry points need to do that from
/// outside the widget tree:
///
///  * a shared link that arrives as a Google Play install referrer on a FRESH
///    install (`utm_term=<trackId>`), read during startup before there is any
///    navigator or ref, and
///  * a `sangeet://track/<id>` deep link (notification tap, in-app message, or
///    another app's intent), which can also arrive before the first frame.
///
/// Both cases share the same problem: the request can exist before the UI that
/// must service it. A request that arrives too early is QUEUED here and replayed
/// once the root page registers a [deliverer]; a request that arrives while the
/// app is already running is delivered immediately. Without the queue the very
/// first share a listener ever taps — the case the feature exists for — would be
/// dropped silently and the app would just open on Home.
///
/// Only the LAST queued request is kept: two links arriving during one cold start
/// would otherwise race, and the second one is the one the listener just tapped.
library;

import 'dart:async';

/// Delivers one track id by starting it and opening the player.
typedef TrackOpenDeliverer = Future<void> Function(String trackId);

class PendingTrackOpen {
  PendingTrackOpen._();

  static final PendingTrackOpen instance = PendingTrackOpen._();

  /// Installed by the root page once its player panel exists (see
  /// `usePendingTrackOpen`). Null before that, and while the root is torn down.
  TrackOpenDeliverer? deliverer;

  String? _trackId;

  /// Whether a request is waiting for a deliverer.
  bool get hasPending => _trackId != null;

  /// Registers the deliverer and immediately replays anything that was queued
  /// before it existed.
  void attach(TrackOpenDeliverer callback) {
    deliverer = callback;
    unawaited(flush());
  }

  /// Unregisters the deliverer (the root page is going away).
  void detach() {
    deliverer = null;
  }

  /// Queues [trackId], or delivers it now when the app is already up.
  ///
  /// Ignores an empty id so a malformed link cannot clear a good pending request.
  void request(String trackId) {
    final id = trackId.trim();
    if (id.isEmpty) return;
    final deliver = deliverer;
    if (deliver == null) {
      _trackId = id;
      return;
    }
    unawaited(deliver(id));
  }

  /// Delivers the queued request, if there is one and a deliverer is registered.
  Future<void> flush() async {
    final deliver = deliverer;
    final id = take();
    if (deliver == null || id == null) return;
    await deliver(id);
  }

  /// Takes the pending id, clearing it, so a request is delivered exactly once.
  String? take() {
    final id = _trackId;
    _trackId = null;
    return id;
  }

  /// Drops a pending request without delivering it.
  void clear() {
    _trackId = null;
  }
}
