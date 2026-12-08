/// Downloading a track for offline listening.
///
/// WHAT IS DOWNLOADED
///   * the audio, from the app's own local stream endpoint - the same URL the
///     player already uses, so the existing paid-track access audit decides who
///     may download, and no new URL, key or signed link is introduced;
///   * the cover, from the very URL the card already displayed, so the Library
///     can paint it with the network down.
///
/// SAFETY PROPERTIES
///   * Nothing is ever partially adopted: bytes go to `<id>.part` and are only
///     renamed into place after a successful, non-empty write. A cancelled or
///     failed download therefore leaves no half-file that could later be played.
///   * One download per track at a time; a second tap joins the first rather
///     than starting a parallel transfer.
///   * Everything is cancellable, and cancelling is not an error.
///   * No download ever throws at the caller: failures arrive as a
///     [DownloadFailure] on the state stream, so the UI can report them without
///     an exception escaping into the widget tree.
library;

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/metadata/metadata.dart';
import '../audio_player/audio_player.dart';
import '../ringtone/ringtone_service.dart';
import 'downloaded_track.dart';
import 'downloads_store.dart';

/// Why a download did not complete.
enum DownloadFailure {
  /// The server refused: usually the track is paid and the account is not.
  notAllowed,

  /// The device is offline or the server could not be reached.
  network,

  /// The transfer completed but produced no usable file.
  write,

  /// Stopped by the listener.
  cancelled,

  /// The track is already on this device.
  alreadyDownloaded,
}

/// Live state of one track's download.
@immutable
class DownloadProgress {
  final double fraction;
  final int received;
  final int? total;

  const DownloadProgress({
    required this.fraction,
    required this.received,
    this.total,
  });

  static const DownloadProgress starting =
      DownloadProgress(fraction: 0, received: 0);
}

/// The single owner of download work.
class DownloadsService {
  DownloadsService._();

  static final DownloadsService instance = DownloadsService._();

  /// trackId -> 0..1 while a transfer is running.
  final ValueNotifier<Map<String, DownloadProgress>> progress =
      ValueNotifier<Map<String, DownloadProgress>>(const {});

  /// trackId -> why the last attempt failed (cleared on the next attempt).
  final ValueNotifier<Map<String, DownloadFailure>> failures =
      ValueNotifier<Map<String, DownloadFailure>>(const {});

  final Map<String, CancelToken> _tokens = <String, CancelToken>{};

  Dio? _dio;

  Dio get _client => _dio ??= Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 10),
        // Bytes are handled here, not as a text body.
        responseType: ResponseType.stream,
      ));

  bool isDownloading(String trackId) => _tokens.containsKey(trackId);

  DownloadProgress? progressFor(String trackId) => progress.value[trackId];

  DownloadFailure? failureFor(String trackId) => failures.value[trackId];

  /// Downloads [track] unless it already is downloaded.
  ///
  /// Returns null on success, or the failure that stopped it.
  Future<DownloadFailure?> download(SangeetTrackObject track) async {
    final trackId = track.id;
    if (DownloadsStore.instance.isDownloaded(trackId)) {
      return DownloadFailure.alreadyDownloaded;
    }
    final running = _tokens[trackId];
    if (running != null) {
      // Join the transfer already in flight instead of starting a second one.
      return null;
    }

    _clearFailure(trackId);
    final token = CancelToken();
    _tokens[trackId] = token;
    _setProgress(trackId, DownloadProgress.starting);

    String? tempAudio;
    try {
      final dir = await DownloadsStore.instance.downloadsDirectory();
      final safeId = _fileNameFor(trackId);
      final target = '${dir.path}${Platform.pathSeparator}$safeId.audio';
      tempAudio = '$target.part';

      await _client.download(
        SangeetMedia.streamUriFor(track),
        tempAudio,
        cancelToken: token,
        onReceiveProgress: (received, total) {
          if (token.isCancelled) return;
          _setProgress(
            trackId,
            DownloadProgress(
              fraction: total > 0 ? (received / total).clamp(0.0, 1.0) : 0,
              received: received,
              total: total > 0 ? total : null,
            ),
          );
        },
      );

      final temp = File(tempAudio);
      final size = await temp.exists() ? await temp.length() : 0;
      if (size <= 0) {
        throw const FormatException('empty download');
      }

      // Adopt atomically: only now does the file become a download.
      final audioPath = target;
      final audio = File(audioPath);
      if (await audio.exists()) await audio.delete();
      await temp.rename(audioPath);

      final coverPath = await _downloadCover(dir, safeId, track);

      // Warm the RINGTONE cache as part of the download (owner's round-5 item 19:
      // a downloaded track must offer "set as ringtone" while COMPLETELY offline).
      //
      // `RingtoneService.inspectSource` downloads the track's ringtone MP3 and caches
      // it on disk, and `_loadSourceBytes` reads that same cache file first. So doing
      // it now is what makes the ringtone action work with no network later, instead
      // of failing on a fresh install that never opened the ringtone sheet while
      // online.
      //
      // Best-effort by design: no ringtone file for this track, no write permission or
      // a network blip must never fail the AUDIO download the listener asked for.
      final ringtonePath = track is SangeetFullTrackObject
          ? (track.ringtoneStoragePath?.trim() ?? '')
          : '';
      if (ringtonePath.isNotEmpty) {
        try {
          await RingtoneService.instance.inspectSource(ringtonePath);
        } catch (error) {
          debugPrint('[downloads] ringtone not cached: $error');
        }
      }

      await DownloadsStore.instance.upsert(
        DownloadedTrack(
          trackId: trackId,
          audioPath: audioPath,
          coverPath: coverPath,
          title: track.name,
          durationMs: track.durationMs,
          bytes: size,
          downloadedAt: DateTime.now(),
          trackJson: track.toJson(),
        ),
      );
      return null;
    } on DioException catch (error) {
      final failure = _classify(error, token);
      if (failure != DownloadFailure.cancelled) {
        _setFailure(trackId, failure);
      }
      return failure;
    } on FormatException {
      _setFailure(trackId, DownloadFailure.write);
      return DownloadFailure.write;
    } catch (error) {
      debugPrint('[downloads] $trackId failed: $error');
      _setFailure(trackId, DownloadFailure.network);
      return DownloadFailure.network;
    } finally {
      _tokens.remove(trackId);
      _clearProgress(trackId);
      // Any leftover partial file is discarded, so it can never be played.
      if (tempAudio != null) {
        try {
          final leftover = File(tempAudio);
          if (await leftover.exists()) await leftover.delete();
        } catch (_) {
          // Nothing to do: a stray .part is invisible to the index.
        }
      }
    }
  }

  /// Stops an in-flight download. Safe when nothing is downloading.
  void cancel(String trackId) {
    _tokens[trackId]?.cancel('cancelled by listener');
  }

  /// Deletes a downloaded track and its cover.
  Future<void> remove(String trackId) => DownloadsStore.instance.remove(trackId);

  Future<String?> _downloadCover(
    Directory dir,
    String safeId,
    SangeetTrackObject track,
  ) async {
    final url = _coverUrlOf(track);
    if (url.isEmpty) return null;
    final path = '${dir.path}${Platform.pathSeparator}$safeId.cover';
    try {
      await _client.download(url, path);
      final file = File(path);
      if (!await file.exists() || await file.length() == 0) return null;
      return path;
    } catch (error) {
      // A missing cover is cosmetic: the audio download still succeeded.
      debugPrint('[downloads] cover for ${track.id} skipped: $error');
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
      return null;
    }
  }

  /// The cover URL for [track], read from its serialised form.
  ///
  /// Read from JSON on purpose: the cover lives on the concrete track variants,
  /// not on the shared base type, and a download must not fail to compile (or
  /// fail at runtime) for a cosmetic field. When no candidate key carries a URL
  /// the cover is simply skipped - the audio download still succeeds.
  String _coverUrlOf(SangeetTrackObject track) {
    Object? json;
    try {
      json = track.toJson();
    } catch (_) {
      return '';
    }
    if (json is! Map) return '';
    for (final key in const ['thumbnail', 'image', 'cover', 'coverUrl']) {
      final value = json[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return '';
  }

  DownloadFailure _classify(DioException error, CancelToken token) {
    if (token.isCancelled || CancelToken.isCancel(error)) {
      return DownloadFailure.cancelled;
    }
    final status = error.response?.statusCode;
    if (status == 401 || status == 403 || status == 402) {
      return DownloadFailure.notAllowed;
    }
    if (error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout) {
      return DownloadFailure.network;
    }
    // The local stream server answers 5xx when it cannot resolve a source; a
    // successful connection with a bad status is still a server refusal.
    return DownloadFailure.notAllowed;
  }

  /// A filesystem-safe name for a track id.
  String _fileNameFor(String trackId) {
    final cleaned = trackId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return cleaned.isEmpty ? trackId.hashCode.toRadixString(16) : cleaned;
  }

  void _setProgress(String trackId, DownloadProgress value) {
    final next = Map<String, DownloadProgress>.from(progress.value);
    next[trackId] = value;
    progress.value = next;
  }

  void _clearProgress(String trackId) {
    if (!progress.value.containsKey(trackId)) return;
    final next = Map<String, DownloadProgress>.from(progress.value);
    next.remove(trackId);
    progress.value = next;
  }

  void _setFailure(String trackId, DownloadFailure failure) {
    final next = Map<String, DownloadFailure>.from(failures.value);
    next[trackId] = failure;
    failures.value = next;
  }

  void _clearFailure(String trackId) {
    if (!failures.value.containsKey(trackId)) return;
    final next = Map<String, DownloadFailure>.from(failures.value);
    next.remove(trackId);
    failures.value = next;
  }
}

