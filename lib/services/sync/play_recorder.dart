/// Records a play as soon as it starts, durably, without touching the network.
///
/// WHERE IT IS CALLED FROM
///   `AudioPlayerNotifier`'s play entry points (load / addTrack / jumpToTrack).
///   It must be cheap and synchronous-ish: the player is starting, and a slow
///   recorder would show up as a stall. So [record] only appends to the queue and
///   writes the queue file; uploading happens later, off the playback path.
///
/// FAILURE POLICY
///   Nothing here throws to its caller. A play that cannot be queued is lost - and
///   that is the correct trade: a missing count is cosmetic, a broken play button
///   is not.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'play_queue.dart';
import 'user_data_api.dart';

class PlayRecorder {
  PlayRecorder._();

  static final PlayRecorder instance = PlayRecorder._();

  final PlayQueue queue = PlayQueue();
  final Random _random = Random();

  File? _file;
  bool _loaded = false;

  bool get isLoaded => _loaded;

  /// Loads the queue from disk. Safe to call more than once.
  Future<void> initialize() async {
    if (_loaded) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final folder = Directory('${dir.path}${Platform.pathSeparator}sync');
      if (!await folder.exists()) await folder.create(recursive: true);
      _file = File('${folder.path}${Platform.pathSeparator}plays.json');
      if (await _file!.exists()) {
        final text = await _file!.readAsString();
        queue.loadJson(text.trim().isEmpty ? null : jsonDecode(text));
      }
    } catch (error) {
      debugPrint('[sync] play queue unavailable: $error');
    }
    _loaded = true;
  }

  /// Appends one play. Never throws, never awaits the network.
  void record(String trackId, {double seconds = 0, bool completed = false}) {
    if (trackId.isEmpty) return;
    try {
      final playId = '${DateTime.now().microsecondsSinceEpoch}-'
          '${_random.nextInt(1 << 32)}';
      queue.add(PlayEvent(
        playId: playId,
        trackId: trackId,
        playedAt: DateTime.now(),
        seconds: seconds,
        completed: completed,
      ));
      unawaited(_persist());
    } catch (error) {
      debugPrint('[sync] play not queued: $error');
    }
  }

  /// Uploads the oldest batch and drops exactly the events the server confirmed.
  ///
  /// Returns the number stored. A network failure returns 0 and keeps everything,
  /// so the next attempt sends the same events again - which is safe because the
  /// server is idempotent per playId.
  Future<int> flush(UserDataApi api, {int batch = 200}) async {
    if (queue.isEmpty) return 0;
    try {
      final pending = queue.peek(batch);
      if (pending.isEmpty) return 0;
      final confirmed = await api.uploadPlays(pending);
      if (confirmed.isEmpty) return 0;
      queue.confirm(confirmed);
      await _persist();
      return confirmed.length;
    } catch (error) {
      debugPrint('[sync] flush failed: $error');
      return 0;
    }
  }

  /// Drops everything (consent withdrawn, or sign-out).
  Future<void> discard() async {
    queue.clear();
    await _persist();
  }

  Future<void> _persist() async {
    final file = _file;
    if (file == null) return;
    try {
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(queue.toJson()), flush: true);
      await temp.rename(file.path);
    } catch (error) {
      debugPrint('[sync] could not save play queue: $error');
    }
  }
}
