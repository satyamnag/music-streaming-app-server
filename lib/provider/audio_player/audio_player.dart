import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:sangeet/modules/monetization/premium_access.dart';
import 'package:sangeet/provider/auth/clerk_auth_provider.dart';
import 'package:sangeet/services/audio_player/playlist_mode.dart';
import 'package:sangeet/extensions/list.dart';
import 'package:sangeet/models/database/database.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/services/downloads/downloads_store.dart';
import 'package:sangeet/services/sync/play_recorder.dart';
import 'package:sangeet/provider/audio_player/state.dart';
import 'package:sangeet/provider/database/database.dart';
import 'package:sangeet/provider/discord_provider.dart';
import 'package:sangeet/services/audio_player/audio_player.dart';
import 'package:sangeet/services/logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _log(String msg) {
  print('[SANGEET] $msg');
}

class AudioPlayerNotifier extends Notifier<AudioPlayerState> {
  /// Last track id recorded as a play, so resuming or seeking never counts again.
  String? _lastRecordedPlayTrack;

  /// Whether [track] is already on this device, so it can be replayed without a
  /// network and without a live session.
  ///
  /// [DownloadsStore.audioPathFor] is synchronous and re-checks the file exists,
  /// which is what makes this safe to call from a gate: a stale index entry for a
  /// file the listener deleted answers null, so the exemption cannot be claimed
  /// for audio that is not really there.
  bool _hasLocalCopy(SangeetTrackObject? track) {
    if (track == null) return false;
    if (track is SangeetLocalTrackObject) return true;
    return DownloadsStore.instance.audioPathFor(track.id) != null;
  }

  /// Whether playback of a KNOWN track may start.
  ///
  /// Listening to ANY track — free or paid — requires a signed-in user, so every
  /// path that could start audio is guarded by this. It answers without a
  /// `BuildContext` because the notifier has none; the UI surfaces ask the user
  /// to sign in themselves (`PremiumAccess.gateTrackPlay` / `gateAlbumPlay` /
  /// `requireSignInToPlay`), and this is the last line of defence for any path
  /// that does not — including auto-advance and the endless-playback radio append.
  ///
  /// The one exception is the owner's rule for downloads: a track whose bytes are
  /// already on this device plays completely offline and signed out. Without it,
  /// a listener in airplane mode had nothing playable at all, because Clerk
  /// cannot refresh a session with no network and the auth mirror reads OUT.
  bool _playbackAllowedFor(SangeetTrackObject? track) =>
      PremiumAccess.isPlaybackAllowedForTrack(
        ref,
        locallyPlayable: _hasLocalCopy(track),
      );

  void _assertAllowedTracks(Iterable<SangeetTrackObject> tracks) {
    assert(
      tracks.every(
        (track) =>
            track is SangeetFullTrackObject || track is SangeetLocalTrackObject,
      ),
      'All tracks must be either SangeetFullTrackObject or SangeetLocalTrackObject',
    );
  }

  void _assertAllowedTrack(SangeetTrackObject tracks) {
    assert(
      tracks is SangeetFullTrackObject || tracks is SangeetLocalTrackObject,
      'Track must be either SangeetFullTrackObject or SangeetLocalTrackObject',
    );
  }

  Future<void> _syncSavedState() async {
    final database = ref.read(databaseProvider);

    var playerState =
        await database.select(database.audioPlayerStateTable).getSingleOrNull();

    if (playerState == null) {
      await database.into(database.audioPlayerStateTable).insert(
            AudioPlayerStateTableCompanion.insert(
              playing: audioPlayer.isPlaying,
              loopMode: audioPlayer.loopMode,
              shuffled: audioPlayer.isShuffled,
              collections: <String>[],
              tracks: const Value(<SangeetTrackObject>[]),
              currentIndex: const Value(0),
              id: const Value(0),
            ),
          );

      playerState =
          await database.select(database.audioPlayerStateTable).getSingle();
    } else {
      await audioPlayer.setLoopMode(playerState.loopMode);
      await audioPlayer.setShuffle(playerState.shuffled);
    }

    final tracks = playerState.tracks;
    final currentIndex = playerState.currentIndex;

    // A queue saved by a previous session must not be handed to a signed-out
    // user: playback needs a signed-in user, so restoring it would only surface
    // a queue that can never play (the local stream server refuses every request
    // from a signed-out client). The saved rows are left untouched, so a user who
    // signs in gets their queue back on the next launch.
    if (tracks.isNotEmpty && !await _playbackAllowedWhenKnown()) {
      AppLogger.log.i(
        'Saved playback queue not restored: sign-in is required to listen.',
      );
      return;
    }

    if (tracks.isEmpty && state.tracks.isNotEmpty) {
      await _updatePlayerState(
        AudioPlayerStateTableCompanion(
          tracks: Value(state.tracks),
          currentIndex: Value(currentIndex),
        ),
      );
    } else if (tracks.isNotEmpty) {
      // Ensure the local playback server has bound a port before building the
      // stream URLs. Otherwise restored tracks get http://127.0.0.1:0/... and
      // mpv fails with "Port missing in uri" (matches load()'s pattern).
      await SangeetMedia.ensurePortReady();
      state = state.copyWith(
        tracks: tracks,
        currentIndex: currentIndex,
      );
      await audioPlayer.openPlaylist(
        tracks.asMediaList(),
        initialIndex: currentIndex,
        autoPlay: false,
      );
    }

    if (playerState.collections.isNotEmpty) {
      state = state.copyWith(
        collections: playerState.collections,
      );
    }
  }

  Future<void> _updatePlayerState(
    AudioPlayerStateTableCompanion companion,
  ) async {
    final database = ref.read(databaseProvider);

    await (database.update(database.audioPlayerStateTable)
          ..where((tb) => tb.id.equals(0)))
        .write(companion);
  }

  /// Awaits the auth state while it is still loading.
  ///
  /// Returns `true` when the answer is unknown (provider error or timeout), so an
  /// auth hiccup can never discard a user's saved queue. The stream server and
  /// [_playbackAllowedFor] still enforce the rule at playback time, so returning
  /// `true` here only decides whether the queue is *restored*, never whether
  /// audio may play.
  Future<bool> _playbackAllowedWhenKnown() async {
    if (!PremiumAccess.loginRequiredForPlayback) return true;
    try {
      final auth = await ref
          .read(clerkAuthProvider.future)
          .timeout(const Duration(seconds: 10));
      return auth.signedIn;
    } catch (_) {
      return true;
    }
  }

  @override
  build() {
    final subscriptions = [
      audioPlayer.playingStream.listen((playing) async {
        try {
          state = state.copyWith(playing: playing);

            // Listening data: a play is a track that BEGINS playing. This is the
            // definitive signal, so it also covers the mini-player and full-player
            // play buttons, which the load()/jumpToTrack() hooks cannot see. The
            // de-dupe keeps a resume or a seek from counting twice.
            if (playing) {
              final startedTrack = state.activeTrack;
              final startedId = startedTrack?.id;
              if (startedId != null &&
                  startedId.isNotEmpty &&
                  startedId != _lastRecordedPlayTrack) {
                _lastRecordedPlayTrack = startedId;
                _recordPlayStart(startedTrack);
              }
            }

          await _updatePlayerState(
            AudioPlayerStateTableCompanion(
              playing: Value(playing),
            ),
          );
        } catch (e, stack) {
          AppLogger.reportError(e, stack);
        }
      }),
      audioPlayer.loopModeStream.listen((loopMode) async {
        try {
          state = state.copyWith(loopMode: loopMode);

          await _updatePlayerState(
            AudioPlayerStateTableCompanion(
              loopMode: Value(loopMode),
            ),
          );
        } catch (e, stack) {
          AppLogger.reportError(e, stack);
        }
      }),
      audioPlayer.shuffledStream.listen((shuffled) async {
        try {
          state = state.copyWith(shuffled: shuffled);

          await _updatePlayerState(
            AudioPlayerStateTableCompanion(
              shuffled: Value(shuffled),
            ),
          );
        } catch (e, stack) {
          AppLogger.reportError(e, stack);
        }
      }),
      audioPlayer.playlistStream.listen((tracks) async {
        try {
          state = state.copyWith(
            tracks: tracks,
            currentIndex: state.currentIndex.clamp(0, tracks.isEmpty ? 0 : tracks.length - 1),
          );

          await _updatePlayerState(
            AudioPlayerStateTableCompanion(
              currentIndex: Value(state.currentIndex),
              tracks: Value(state.tracks),
            ),
          );
        } catch (e, stack) {
          AppLogger.reportError(e, stack);
        }
      }),
      // Sync the current index whenever the engine changes tracks (next /
      // previous / auto-advance / jump). This keeps the mini-player and
      // PlayerView activeTrack in sync with the actually playing track.
      audioPlayer.currentIndexChangedStream.listen((index) async {
        try {
          state = state.copyWith(currentIndex: index);
          await _updatePlayerState(
            AudioPlayerStateTableCompanion(
              currentIndex: Value(index),
            ),
          );
        } catch (e, stack) {
          AppLogger.reportError(e, stack);
        }
      }),
    ];

    _syncSavedState();

    // Signing out must stop listening. Playback requires a signed-in user, so a
    // queue left playing (or left in the mini player) after sign-out could only
    // fail on the next track — the stream server refuses signed-out requests.
    // Stopping here keeps the player truthful instead of showing a queue that
    // can never produce sound. Only a real signed-in -> signed-out transition
    // triggers it, so the first auth read at launch is never mistaken for one.
    //
    // EXCEPT a downloaded track (owner rule, 2026-12-11). Offline, Clerk cannot
    // refresh, so this transition fires a few seconds after a launch with no
    // network even though the listener never signed out — measured on a device:
    // the download started, then went silent at 00:07 and sat paused. A local
    // file needs no session, so a locally playable track keeps playing.
    ref.listen(clerkAuthProvider, (previous, next) {
      final wasSignedIn = previous?.valueOrNull?.signedIn == true;
      final isSignedIn = next.valueOrNull?.signedIn == true;
      if (wasSignedIn && !isSignedIn) {
        if (_hasLocalCopy(state.activeTrack)) {
          _log('signed out: keeping the local download playing');
          return;
        }
        unawaited(stop());
      }
    });

    ref.onDispose(() {
      for (final subscription in subscriptions) {
        subscription.cancel();
      }
    });

    return AudioPlayerState(
      loopMode: audioPlayer.loopMode,
      playing: audioPlayer.isPlaying,
      shuffled: audioPlayer.isShuffled,
      tracks: [],
      collections: [],
    );
  }

  // Collection related methods
  Future<void> addCollections(List<String> collectionIds) async {
    state = state.copyWith(collections: [
      ...state.collections,
      ...collectionIds,
    ]);

    await _updatePlayerState(
      AudioPlayerStateTableCompanion(
        collections: Value(state.collections),
      ),
    );
  }

  Future<void> addCollection(String collectionId) async {
    await addCollections([collectionId]);
  }

  Future<void> removeCollections(List<String> collectionIds) async {
    state = state.copyWith(
      collections: state.collections
          .where((element) => !collectionIds.contains(element))
          .toList(),
    );

    await _updatePlayerState(
      AudioPlayerStateTableCompanion(
        collections: Value(state.collections),
      ),
    );
  }

  Future<void> removeCollection(String collectionId) async {
    await removeCollections([collectionId]);
  }

  Future<void> addTracksAtFirst(
    Iterable<SangeetTrackObject> tracks, {
    bool allowDuplicates = false,
  }) async {
    _assertAllowedTracks(tracks);
    if (state.tracks.length == 1) {
      return addTracks(tracks);
    }

    final addableTracks = tracks
        .where(
          (track) =>
              allowDuplicates ||
              !state.tracks.any((element) => _compareTracks(element, track)),
        )
        .toList();

    state = state.copyWith(
      tracks: [...addableTracks, ...state.tracks],
    );

    for (int i = 0; i < addableTracks.length; i++) {
      final track = addableTracks.elementAt(i);

      await SangeetMedia.ensurePortReady();
      await audioPlayer.addTrackAt(
        SangeetMedia(track),
        max(state.currentIndex, 0) + i + 1,
      );
    }

    await _updatePlayerState(
      AudioPlayerStateTableCompanion(
        tracks: Value(state.tracks),
        currentIndex: Value(max(state.currentIndex, 0)),
      ),
    );
  }

  Future<void> addTrack(SangeetTrackObject track) async {
    _assertAllowedTrack(track);

    if (state.tracks.any((element) => _compareTracks(element, track))) return;

    state = state.copyWith(
      tracks: [...state.tracks, track],
    );

    await SangeetMedia.ensurePortReady();
    await audioPlayer.addTrack(SangeetMedia(track));

    await _updatePlayerState(
      AudioPlayerStateTableCompanion(
        tracks: Value(state.tracks),
        currentIndex: Value(max(state.currentIndex, 0)),
      ),
    );
  }

  Future<void> addTracks(Iterable<SangeetTrackObject> tracks) async {
    _assertAllowedTracks(tracks);

    state = state.copyWith(
      tracks: [...state.tracks, ...tracks],
    );

    for (final track in tracks) {
      await SangeetMedia.ensurePortReady();
      await audioPlayer.addTrack(SangeetMedia(track));
    }

    await _updatePlayerState(
      AudioPlayerStateTableCompanion(
        tracks: Value(state.tracks),
        currentIndex: Value(max(state.currentIndex, 0)),
      ),
    );
  }

  Future<void> removeTrack(String trackId) async {
    final index = state.tracks.indexWhere((element) => element.id == trackId);

    if (index == -1) return;

    state = state.copyWith(
      tracks: List.of(state.tracks)..removeAt(index),
    );

    await audioPlayer.removeTrack(index);

    await _updatePlayerState(
      AudioPlayerStateTableCompanion(
        tracks: Value(state.tracks),
        currentIndex: Value(max(state.currentIndex, 0)),
      ),
    );
  }

  Future<void> removeTracks(Iterable<String> trackIds) async {
    // Compute the REAL positions in the ORIGINAL queue. Indexing the filtered
    // stream (the old `mapIndexed` over a `where()`) renumbered from 0..n-1 and
    // told the engine to remove the TOP of the queue instead of the selected
    // tracks — e.g. "Undo add album" deleted the wrong engine tracks.
    final idSet = trackIds.toSet();
    final indexes = <int>[];
    for (var i = 0; i < state.tracks.length; i++) {
      if (idSet.contains(state.tracks[i].id)) indexes.add(i);
    }

    final tracks = state.tracks.where(
      (element) => !idSet.contains(element.id),
    );

    state = state.copyWith(
      tracks: tracks.toList(),
    );

    // Remove in DESCENDING order: each engine removal shifts every later index
    // down by one, so highest-to-lowest keeps each index valid.
    for (final index in indexes.reversed) {
      await audioPlayer.removeTrack(index);
    }

    await _updatePlayerState(
      AudioPlayerStateTableCompanion(
        tracks: Value(state.tracks),
        currentIndex: Value(max(state.currentIndex, 0)),
      ),
    );
  }

  bool _compareTracks(SangeetTrackObject a, SangeetTrackObject b) {
    if (a.runtimeType != b.runtimeType) {
      return false;
    }

    return a is SangeetLocalTrackObject && b is SangeetLocalTrackObject
        ? a.path == b.path
        : a.id == b.id;
  }

  Future<void> load(
    List<SangeetTrackObject> tracks, {
    int initialIndex = 0,
    bool autoPlay = false,
  }) async {
    _log('load() called: ${tracks.length} tracks, port=${SangeetMedia.serverPort}');
    _assertAllowedTracks(tracks);

    // Listening requires a signed-in user for EVERY track, free or paid. This
    // covers every caller that starts a queue without going through a UI gate
    // (home shelves, the specials carousel, "play all", start-radio, ...).
    //
    // The track that actually starts the queue is exempt when it is already on
    // this device: a download must play in airplane mode, signed out (owner rule,
    // 2026-12-11). Streamed tracks keep the full requirement.
    final startingTrack = tracks.isEmpty
        ? null
        : tracks[initialIndex.clamp(0, tracks.length - 1)];
    if (!_playbackAllowedFor(startingTrack)) {
      _log('load(): blocked - sign-in is required to listen');
      return;
    }
    // One play per start: only when this load actually begins playback, and only
    // for the track that starts. Preparing a queue is not listening.
    if (autoPlay && initialIndex >= 0 && initialIndex < tracks.length) {
      _recordPlayStart(tracks[initialIndex]);
    }

    // The resolved-stream cache is deliberately NOT cleared here any more.
    //
    // It used to be, to stop a stale signed URL from a previous playlist being
    // reused. That is already handled per entry: the playback server treats a
    // cached URL older than _streamUrlMaxAge (20 min) as a MISS and re-resolves it
    // (see _getSourcedTrack), so an expired URL can never be served whatever the
    // playlist. Clearing the whole map on every tap only guaranteed that the very
    // track the user just tapped was a cache MISS, forcing a fresh network resolve
    // before the first byte could be sent — and it threw away the work
    // prewarmHomeStreamsProvider had just done, whose entire purpose is "so that
    // tapping a song starts playback almost instantly (the signed URL is already
    // resolved and cached)". That is the delay this removes.
    //
    // The map is bounded by the catalogue size, so letting entries expire on their
    // own age costs a few dozen small objects rather than growing without limit.

    _log('load(): ensuring port ready...');
    await SangeetMedia.ensurePortReady();
    _log('load(): port ready=${SangeetMedia.serverPort}');

    final allTracks = tracks.toList();

    // The track the caller tapped, resolved from the ORIGINAL list before any
    // de-duplication, plus the URI it will stream from.
    final requested =
        allTracks[initialIndex.clamp(0, allTracks.length - 1)];
    final requestedUri = SangeetMedia(requested).uri;

    final medias = allTracks.asMediaList().unique((a, b) => a.uri == b.uri);

    _log('load(): ${medias.length} medias after filter');
    if (medias.isNotEmpty) {
      _log('load(): first media uri=${medias.first.uri}');
    }

    if (medias.isEmpty) {
      _log('load(): FAILED - medias is empty');
      return;
    }

    // Re-locate the tapped track in the FILTERED list.
    //
    // The caller's index indexes the list it passed in. De-duplication can drop
    // entries before that index, so reusing it would select a DIFFERENT track -
    // and when the drop pushed the index past the end of the filtered list,
    // `openPlaylist`'s `initialIndex <= length - 1` assert failed (and, in a
    // release build, the platform call threw), which is how a tap on a track
    // could produce no audio at all.
    var resolvedIndex = medias.indexWhere((media) => media.uri == requestedUri);
    if (resolvedIndex < 0) resolvedIndex = 0;

    state = state.copyWith(
      // These are filtered tracks as well
      tracks: medias.map((media) => media.track).toList(),
      currentIndex: resolvedIndex,
      collections: [],
    );

    _log('load(): state.tracks set, calling openPlaylist...');
    try {
      await audioPlayer.openPlaylist(
        medias,
        initialIndex: resolvedIndex,
        autoPlay: autoPlay,
      );
      _log('load(): openPlaylist completed');
    } catch (e, stack) {
      // Never let a failed load disappear into an unhandled async error: that
      // is indistinguishable from "the play button does nothing". The failure
      // is logged (and forwarded to the crash reporter) and the queue state
      // stays populated, so the next tap - or the mini player's own play button
      // - simply tries again.
      _log('load(): openPlaylist FAILED: $e');
      AppLogger.reportError(e, stack);
    }

    // Restore saved playback position after crash/restart
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedIdx = prefs.getInt('last_track_index') ?? -1;
      final savedPos = prefs.getInt('last_position_ms') ?? 0;
      if (savedIdx >= 0 && savedIdx == resolvedIndex && savedPos > 0) {
        await audioPlayer.seek(Duration(milliseconds: savedPos));
        // Clear saved position so it only restores once
        await prefs.remove('last_position_ms');
        await prefs.remove('last_track_index');
      }
    } catch (_) {}

    await _updatePlayerState(
      AudioPlayerStateTableCompanion(
        tracks: Value(state.tracks),
        currentIndex: Value(max(state.currentIndex, 0)),
      ),
    );
  }

  Future<void> swapActiveSource() async {
    if (state.tracks.isEmpty || state.activeTrack is! SangeetFullTrackObject) {
      return;
    }

    if (!_playbackAllowedFor(state.activeTrack)) return;

    final oldState = state;
    await audioPlayer.stop();

    await load(
      oldState.tracks,
      initialIndex: oldState.currentIndex,
      autoPlay: true,
    );
    state = state.copyWith(
      collections: oldState.collections,
      loopMode: oldState.loopMode,
      playing: oldState.playing,
      shuffled: false,
    );
    await audioPlayer.setLoopMode(oldState.loopMode);
    await _updatePlayerState(
      AudioPlayerStateTableCompanion(
        tracks: Value(state.tracks),
        currentIndex: Value(state.currentIndex),
        collections: Value(state.collections),
        loopMode: Value(state.loopMode),
        playing: Value(state.playing),
        shuffled: Value(state.shuffled),
      ),
    );
  }

  /// Records one play for a track that is genuinely starting.
  ///
  /// Called only from the two places a listener starts something: a queue load
  /// with autoPlay, or a jump to a queued track. Adding to the queue is not a
  /// play, and neither is preparing a queue, so neither is recorded.
  ///
  /// Wrapped so a recording problem can never interfere with playback.
  void _recordPlayStart(SangeetTrackObject? track) {
    try {
      if (track == null) return;
      // THE DURATION MUST TRAVEL WITH THE PLAY (owner report, 2026-12-12).
      //
      // This used to send the id alone, so every uploaded row carried
      // `seconds = 0`. The account therefore counted the plays correctly (20 songs,
      // 4 devotional days) while its TOTAL TIME was zero - and because My Bhakti now
      // reads the account, Listening Time showed 0.0 h and the chart was empty.
      //
      // The local computation has always used the track's nominal length ("minutes
      // listened" = the sum of the full lengths of the tracks played). Sending the
      // same number here makes the two sources mean the same thing, which is the whole
      // point of one calculation over two sources.
      PlayRecorder.instance.record(
        track.id,
        seconds: track.durationMs <= 0 ? 0 : track.durationMs / 1000,
      );
    } catch (_) {
      // Losing one count is cosmetic; breaking the play button is not.
    }
  }

  Future<void> jumpToTrack(SangeetTrackObject track) async {    // Jumping to a queued track starts it playing, so it is gated like load().
    if (!_playbackAllowedFor(track)) {
      _log('jumpToTrack(): blocked - sign-in is required to listen');
      return;
    }
    final index =
        state.tracks.toList().indexWhere((element) => element.id == track.id);
    if (index == -1) {
      // Not in the current queue. This used to return silently, which is why a
      // tap on the Downloads screen could do nothing at all: that screen plays a
      // track the listener may never have queued (a fresh launch, or a download
      // they opened directly), so the id was never found and no audio started -
      // with no error and no spinner. Opening it as a one-track queue is the
      // behaviour the tap clearly means.
      _log('jumpToTrack(): not queued, opening it as a one-track queue');
      return load(<SangeetTrackObject>[track], initialIndex: 0, autoPlay: true);
    }
    _recordPlayStart(track);
    await audioPlayer.jumpTo(index);
  }

  /// Original / Karaoke switch. Reloads the currently playing track with the
  /// karaoke audio variant (when one exists) and restores the playhead, so the
  /// switch is seamless. The karaoke variant is served by the local stream
  /// server via `?variant=karaoke`, which falls back to the original if no
  /// karaoke file exists.
  Future<void> toggleKaraoke({
    required bool karaoke,
    Duration? position,
  }) async {
    await SangeetMedia.ensurePortReady();
    await audioPlayer.setKaraoke(karaoke);
  }

  Future<void> moveTrack(int oldIndex, int newIndex) async {
    if (oldIndex == newIndex ||
        newIndex < 0 ||
        oldIndex < 0 ||
        newIndex > state.tracks.length - 1 ||
        oldIndex > state.tracks.length - 1) {
      return;
    }

    await audioPlayer.moveTrack(oldIndex, newIndex);
  }

  Future<void> stop() async {
    state = state.copyWith(
      tracks: [],
      currentIndex: 0,
      collections: [],
      loopMode: PlaylistMode.none,
      playing: false,
      shuffled: false,
    );
    await audioPlayer.stop();
    await _updatePlayerState(
      AudioPlayerStateTableCompanion(
        tracks: Value(state.tracks),
        currentIndex: const Value(0),
        collections: const Value(<String>[]),
        loopMode: const Value(PlaylistMode.none),
        playing: const Value(false),
        shuffled: const Value(false),
      ),
    );
    ref.read(discordProvider.notifier).clear();
  }
}

final audioPlayerProvider =
    NotifierProvider<AudioPlayerNotifier, AudioPlayerState>(
  () => AudioPlayerNotifier(),
);
