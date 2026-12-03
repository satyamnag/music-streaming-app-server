/// Durable local queue for listening events, ready to sync with the API.
///
/// WHY A QUEUE
/// -----------
/// A play happens whether or not the phone has a connection, and losing it would
/// make the per-track counter and the My Bhakti totals wrong. Events are therefore
/// appended here first and uploaded later; the upload is idempotent because each
/// event carries a `playId` the API de-duplicates on.
///
/// The queue is pure Dart (no Flutter, no network) so its behaviour - ordering,
/// de-duplication, bounding, tolerance of corrupt input - is unit-tested directly.
/// Persistence and HTTP live in `user_data_sync.dart`.
library;

/// One play that has happened on this device.
class PlayEvent {
  final String playId;
  final String trackId;
  final DateTime playedAt;
  final double seconds;
  final bool completed;

  const PlayEvent({
    required this.playId,
    required this.trackId,
    required this.playedAt,
    this.seconds = 0,
    this.completed = false,
  });

  Map<String, dynamic> toJson() => {
        'playId': playId,
        'trackId': trackId,
        'playedAt': playedAt.toUtc().toIso8601String(),
        'seconds': seconds,
        'completed': completed,
      };

  /// Returns null for an unusable record: one bad row must cost that row only.
  static PlayEvent? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = raw.cast<Object?, Object?>();
    final playId = map['playId']?.toString() ?? '';
    final trackId = map['trackId']?.toString() ?? '';
    if (playId.isEmpty || trackId.isEmpty) return null;
    return PlayEvent(
      playId: playId,
      trackId: trackId,
      playedAt: DateTime.tryParse(map['playedAt']?.toString() ?? '') ?? DateTime.now(),
      seconds: _asDouble(map['seconds']),
      completed: map['completed'] == true,
    );
  }

  static double _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }
}

/// The queue itself: newest last, drained oldest first.
class PlayQueue {
  /// Hard cap. A listener offline for a long time still uploads eventually; the
  /// oldest events are dropped rather than letting the file grow without bound.
  static const int maxEvents = 5000;

  final List<PlayEvent> _events = <PlayEvent>[];
  final Set<String> _ids = <String>{};

  int get length => _events.length;
  bool get isEmpty => _events.isEmpty;
  List<PlayEvent> get events => List.unmodifiable(_events);

  /// Adds an event, ignoring one whose id is already queued (a retry, or a
  /// double hook). Returns true when it was added.
  bool add(PlayEvent event) {
    if (_ids.contains(event.playId)) return false;
    _events.add(event);
    _ids.add(event.playId);
    while (_events.length > maxEvents) {
      final dropped = _events.removeAt(0);
      _ids.remove(dropped.playId);
    }
    return true;
  }

  /// The oldest [limit] events, without removing them.
  ///
  /// Removing only after the server confirmed keeps a failed upload from losing
  /// plays: [confirm] is the caller's "these are stored" signal.
  List<PlayEvent> peek(int limit) {
    final count = limit <= 0 ? 0 : (limit > _events.length ? _events.length : limit);
    return _events.sublist(0, count);
  }

  /// Drops the given ids, whether or not they are still queued.
  void confirm(Iterable<String> playIds) {
    final ids = playIds.toSet();
    if (ids.isEmpty) return;
    _events.removeWhere((event) => ids.contains(event.playId));
    _ids.removeAll(ids);
  }

  void clear() {
    _events.clear();
    _ids.clear();
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'events': [for (final event in _events) event.toJson()],
      };

  /// Tolerant load: a corrupt file yields an empty queue, never an exception.
  void loadJson(Object? decoded) {
    clear();
    if (decoded is! Map) return;
    final raw = decoded.cast<Object?, Object?>()['events'];
    if (raw is! List) return;
    for (final item in raw) {
      final event = PlayEvent.tryFromJson(item);
      if (event != null) add(event);
    }
  }
}
