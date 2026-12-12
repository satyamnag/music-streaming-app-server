import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:sangeet/collections/env.dart';
import 'package:sangeet/services/ringtone/mp3_frames.dart';
import 'package:sangeet/services/ringtone/ringtone_clip.dart';
import 'package:sangeet/services/sourced_track/r2_url.dart';
import 'package:sangeet/utils/platform.dart';

/// Which system sound to replace.
///
/// Android exposes three independent defaults; all three accept the same kind
/// of audio file, so one enum is enough to drive the native call.
enum RingtoneType { ringtone, notification, alarm }

/// Outcome of a ringtone attempt.
///
/// The bool-returning [RingtoneService.setFromStoragePath] is kept for callers
/// that only need success/failure; the richer result lets the UI say what
/// actually went wrong instead of a single "could not set ringtone".
enum RingtoneResult {
  /// The device now uses the requested sound.
  success,

  /// Not an Android build: there is no API to set a ringtone.
  unsupportedPlatform,

  /// The R2 CDN base is not configured, so no file can be fetched.
  storageNotConfigured,

  /// The listener has not granted "modify system settings" (`WRITE_SETTINGS`).
  noPermission,

  /// The ringtone file could not be fetched.
  downloadFailed,

  /// The file is not MPEG audio this app can measure and cut.
  unsupportedAudio,

  /// The track's ringtone MP3 is shorter than the 25 s minimum.
  sourceTooShort,

  /// No 25-30 s window fits in the source, or the cut failed verification.
  windowUnavailable,

  /// The cut ringtone could not be written to a temporary file.
  writeFailed,

  /// Android refused to insert or apply the file.
  nativeFailed,
}

/// True when the app was compiled with an R2 CDN base, i.e. when
/// [setFromStoragePath] can build a URL at all. Exposed so tests can assert the
/// correct branch without hardcoding the build environment.
bool get r2ConfiguredForTest => Env.r2BaseUrl.trim().isNotEmpty;

/// What this track's ringtone file offers, measured from its own bytes.
class RingtoneSource {
  /// Full length of the track's ringtone MP3.
  final int durationMs;

  const RingtoneSource({required this.durationMs});

  /// Whether a compliant 25-30 s custom clip can be cut from it at all.
  bool get canCreateCustom => durationMs >= RingtoneRules.minDurationMs;
}

/// Dart side of the native ringtone bridge.
///
/// ## What it can do
///  * [setFromStoragePath] / [setDefaultFromStoragePath] - use the track's own
///    ringtone MP3 as-is (the "available ringtone").
///  * [setCustomFromStoragePath] - cut a **25-30 second** clip out of that MP3
///    and use the clip (the "custom ringtone").
///
/// Both are repeatable with NO limit: there is no counter, no quota and no
/// per-track restriction in this class. The only gates are the platform, the
/// `WRITE_SETTINGS` grant, and `RingtoneAccess` (signed-in user, and a paid plan
/// for a paid track), which the screens apply before calling in.
///
/// ## Platform behaviour
/// Ringtones are an Android-only concept: iOS has no public API to set one and
/// desktop platforms have no equivalent, so every method is a safe no-op that
/// returns false / [RingtoneResult.unsupportedPlatform] there. Callers must
/// hide the UI affordance on those platforms.
///
/// Android additionally requires the user to grant "modify system settings"
/// (`WRITE_SETTINGS`), which is a special permission the user grants through a
/// system screen - not a runtime prompt. [canWrite] reports whether that has
/// happened; [requestWrite] opens the screen where they grant it.
///
/// ## Failure behaviour
/// No method throws. A failed ringtone must never crash the player, so every
/// error is mapped to a result.
class RingtoneService {
  RingtoneService._();
  static final RingtoneService instance = RingtoneService._();

  static const _channel = MethodChannel('com.soulfulbhakti.app/ringtone');

  /// Where the fetched ringtone MP3 and the cut clip are written. The OS owns
  /// this directory and may clear it; it is only ever a cache.
  static const _cacheFolder = 'ringtone_sources';

  Dio? _dio;
  Dio get _client => _dio ??= Dio();

  /// Ringtones can only be set on Android.
  ///
  /// Overridable for tests: `dart:io`'s platform check is false under the test
  /// runner, which would otherwise make every method a no-op and leave the
  /// bridge untestable. Production never changes this.
  ///
  /// ignore: avoid_setters_without_getters
  @visibleForTesting
  static bool Function() isSupportedOverride = () => kIsAndroid;

  /// Lets tests supply the source MP3 bytes instead of fetching them over the
  /// network. Production leaves this null.
  @visibleForTesting
  static Future<Uint8List?> Function(String storagePath)? sourceLoaderOverride;

  bool get isSupported => isSupportedOverride();

  /// True when the user has granted "modify system settings".
  ///
  /// Returns false on any error rather than throwing: a failure here must never
  /// crash the player, it should only hide/disable the action.
  Future<bool> canWrite() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('canWrite') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the system screen where the user grants "modify system settings".
  ///
  /// The user leaves the app for this screen, so callers should re-check
  /// [canWrite] when they resume rather than assuming the grant succeeded.
  Future<void> requestWrite() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<bool>('requestWrite');
    } catch (_) {
      // Swallow: the caller re-checks canWrite() on resume.
    }
  }

  /// Measured length of the ringtone file behind [storagePath], or null when it
  /// cannot be fetched or is not MPEG audio this app can cut.
  ///
  /// The bytes are cached, so a screen can measure first and cut second without
  /// downloading the file twice.
  Future<RingtoneSource?> inspectSource(String storagePath) async {
    if (!isSupported) return null;
    if (storagePath.trim().isEmpty) return null;
    final bytes = await _loadSourceBytes(storagePath);
    if (bytes == null) return null;
    final stream = parseMp3(bytes);
    if (stream == null) return null;
    return RingtoneSource(durationMs: stream.durationMs);
  }

  /// Sets the track's available ringtone as the chosen system sound.
  ///
  /// Downloads the ringtone stored at [storagePath] (an R2 object key) and sets
  /// it as the chosen system sound. Returns false - never throws - when the
  /// platform is unsupported, the R2 CDN base is not configured, the user has
  /// not granted `WRITE_SETTINGS`, or the download/MediaStore insert fails.
  ///
  /// Kept as a bool for existing callers; [setDefaultFromStoragePath] is the
  /// same operation with a reason attached.
  Future<bool> setFromStoragePath(String storagePath, RingtoneType type) async {
    final result = await setDefaultFromStoragePath(storagePath, type);
    return result == RingtoneResult.success;
  }

  /// [setFromStoragePath] with a [RingtoneResult] instead of a bool.
  Future<RingtoneResult> setDefaultFromStoragePath(
    String storagePath,
    RingtoneType type,
  ) async {
    if (!isSupported) return RingtoneResult.unsupportedPlatform;
    if (storagePath.trim().isEmpty) {
      return RingtoneResult.storageNotConfigured;
    }

    // Refuse rather than pass a null URL: r2StreamUrl returns null when the CDN
    // base is unconfigured, and the native side cannot fetch without it.
    final url = r2StreamUrl(storagePath);
    if (url == null) return RingtoneResult.storageNotConfigured;

    if (!await canWrite()) return RingtoneResult.noPermission;

    try {
      final ok = await _channel.invokeMethod<bool>('setRingtone', {
        'url': url,
        'type': type.name,
      });
      return ok == true ? RingtoneResult.success : RingtoneResult.nativeFailed;
    } catch (_) {
      return RingtoneResult.nativeFailed;
    }
  }

  /// Cuts a 25-30 second clip out of the track's ringtone MP3 and sets it as
  /// the chosen system sound.
  ///
  /// [startMs] is where the clip should start in the source; [durationMs] is
  /// the requested length and is pinned into the legal 25-30 s window by
  /// [planRingtoneClip]. The finished bytes are re-measured before they reach
  /// Android, and Android re-measures them again, so a non-compliant ringtone
  /// cannot be set even if one side is wrong.
  ///
  /// Nothing here counts how often it is called: [startMs] and [durationMs] may
  /// be set as many times as the listener likes.
  Future<RingtoneResult> setCustomFromStoragePath(
    String storagePath, {
    required int startMs,
    required int durationMs,
    RingtoneType type = RingtoneType.ringtone,
    /// The track's own name, used to build the name the system shows for the clip
    /// (soulfulbhakti-ringtone-<trackname>-<from>-<to>, owner 2026-12-12). An empty
    /// name still produces a valid file - the slug falls back to 	rack.
    String trackName = '',
  }) async {
    if (!isSupported) return RingtoneResult.unsupportedPlatform;
    if (storagePath.trim().isEmpty) {
      return RingtoneResult.storageNotConfigured;
    }
    if (!await canWrite()) return RingtoneResult.noPermission;

    final sourceBytes = await _loadSourceBytes(storagePath);
    if (sourceBytes == null) return RingtoneResult.downloadFailed;

    final stream = parseMp3(sourceBytes);
    if (stream == null) return RingtoneResult.unsupportedAudio;
    if (stream.durationMs < RingtoneRules.minDurationMs) {
      return RingtoneResult.sourceTooShort;
    }

    final plan = planRingtoneClip(
      stream: stream,
      startMs: startMs,
      durationMs: durationMs,
    );
    if (plan == null) return RingtoneResult.windowUnavailable;

    final clip = buildRingtoneClip(sourceBytes, stream, plan);
    if (clip == null) return RingtoneResult.windowUnavailable;

    // Verify the bytes that are about to leave Dart: a clip whose own frames do
    // not add up to 25-30 s is never handed to Android.
    final measured = parseMp3(clip)?.durationMs;
    if (measured == null || !RingtoneRules.isCompliantDuration(measured)) {
      return RingtoneResult.windowUnavailable;
    }

    final clipFile = await _writeClipFile(clip);
    if (clipFile == null) return RingtoneResult.writeFailed;

    try {
      final ok = await _channel.invokeMethod<bool>('setRingtoneFile', {
        'path': clipFile.path,
        'type': type.name,
        // The frame-exact length, measured from the bytes that were just
        // written. Android's own reader only estimates an MP3's duration from
        // its bitrate, and a cut clip carries no header describing itself, so
        // this is the only accurate number available to the media store.
        'durationMs': measured,
        // The name the system shows for this clip (owner, 2026-12-12):
        // `soulfulbhakti-ringtone-<trackname>-<from>-<to>.mp3`. Built here rather than
        // in Kotlin so the format is pure Dart and unit-tested; the native side uses
        // it when present and keeps its own timestamp name otherwise.
        'displayName': ringtoneDisplayName(
          trackName: trackName,
          startMs: startMs,
          endMs: startMs + measured,
        ),
      });
      return ok == true ? RingtoneResult.success : RingtoneResult.nativeFailed;
    } catch (_) {
      return RingtoneResult.nativeFailed;
    } finally {
      // The native side has copied the bytes into the shared media store by
      // now; a private copy left behind would only waste storage.
      try {
        await clipFile.delete();
      } catch (_) {
        // Best effort: the OS clears its own cache directory.
      }
    }
  }

  /// Fetches (or reuses) the raw bytes of the ringtone MP3 behind [storagePath].
  ///
  /// Returns null on any failure - unconfigured CDN, offline device, non-2xx
  /// response, empty body - so callers map it to a friendly message.
  Future<Uint8List?> _loadSourceBytes(String storagePath) async {
    final override = sourceLoaderOverride;
    if (override != null) return override(storagePath);

    final url = r2StreamUrl(storagePath);
    if (url == null) return null;

    final cacheFile = await _cacheFileFor(storagePath);
    if (cacheFile != null) {
      try {
        if (await cacheFile.exists() && await cacheFile.length() > 0) {
          return await cacheFile.readAsBytes();
        }
      } catch (_) {
        // Fall through to a fresh download.
      }
    }

    try {
      final response = await _client.get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 60),
          sendTimeout: const Duration(seconds: 15),
        ),
      );
      final data = response.data;
      if (data == null || data.isEmpty) return null;
      final bytes = data is Uint8List ? data : Uint8List.fromList(data);

      if (cacheFile != null) {
        try {
          await cacheFile.parent.create(recursive: true);
          await cacheFile.writeAsBytes(bytes, flush: true);
        } catch (_) {
          // A cache we cannot write is not a failure: the bytes are in memory.
        }
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<File?> _cacheFileFor(String storagePath) async {
    try {
      final dir = await getTemporaryDirectory();
      return File(
        p.join(dir.path, _cacheFolder, '${_stableHash(storagePath)}.mp3'),
      );
    } catch (_) {
      return null;
    }
  }

  Future<File?> _writeClipFile(Uint8List bytes) async {
    try {
      final dir = await getTemporaryDirectory();
      final file = File(
        p.join(
          dir.path,
          _cacheFolder,
          'custom-${DateTime.now().microsecondsSinceEpoch}.mp3',
        ),
      );
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      return file;
    } catch (_) {
      return null;
    }
  }
}

/// A stable, filesystem-safe cache key for [value].
///
/// FNV-1a over the UTF-8 bytes: `String.hashCode` is not stable between runs,
/// so using it would make the cache miss on every launch.
String _stableHash(String value) {
  var hash = 0x811C9DC5;
  for (final byte in utf8.encode(value)) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}
