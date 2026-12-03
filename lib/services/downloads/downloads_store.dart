/// The index of downloaded tracks, held in memory and persisted as a sidecar
/// JSON file beside the audio itself.
///
/// WHY A FILE AND NOT THE DATABASE
/// -------------------------------
/// `AppDatabase` (Drift) is generated code: adding a table means running
/// `build_runner` and bumping `schemaVersion`. This feature must be safe to ship
/// without regenerating anything, and losing an index of downloads must never
/// risk the user's playlists, history or liked songs. A sidecar file gives both:
/// nothing else can be damaged by it, and a corrupt file costs at most the
/// listing, never the audio (which sits in the same folder and is re-adopted the
/// next time the user downloads or the row is rebuilt).
///
/// INVARIANTS
///   * [audioPathFor] is synchronous, because it is called from the playback
///     layer while building an audio source. It therefore reads memory only.
///   * A missing audio file makes its entry invisible: playback must never be
///     pointed at a file the OS already reclaimed.
///   * Every write is atomic (temp file + rename) so a process death mid-write
///     cannot truncate the index.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'downloaded_track.dart';

/// Pure in-memory index, separated from disk so it can be unit-tested.
class DownloadsIndex {
  final Map<String, DownloadedTrack> _byId = <String, DownloadedTrack>{};

  int get length => _byId.length;

  bool contains(String trackId) => _byId.containsKey(trackId);

  DownloadedTrack? operator [](String trackId) => _byId[trackId];

  String? audioPathFor(String trackId) => _byId[trackId]?.audioPath;

  /// Newest first: the Library shows what was saved most recently at the top.
  List<DownloadedTrack> get all {
    final rows = _byId.values.toList()
      ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    return rows;
  }

  int get totalBytes =>
      _byId.values.fold<int>(0, (sum, row) => sum + row.bytes);

  void upsert(DownloadedTrack row) {
    _byId[row.trackId] = row;
  }

  bool remove(String trackId) => _byId.remove(trackId) != null;

  /// Drops entries whose file is gone, returning the ids it removed.
  List<String> pruneMissingFiles({bool Function(String path)? exists}) {
    final check = exists ?? (path) => File(path).existsSync();
    final gone = <String>[];
    for (final entry in _byId.entries.toList()) {
      if (!check(entry.value.audioPath)) {
        _byId.remove(entry.key);
        gone.add(entry.key);
      }
    }
    return gone;
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'tracks': [for (final row in _byId.values) row.toJson()],
      };

  /// Tolerant load: a malformed entry is skipped, never thrown.
  void loadJson(Object? decoded) {
    _byId.clear();
    if (decoded is! Map) return;
    final tracks = (decoded.cast<Object?, Object?>())['tracks'];
    if (tracks is! List) return;
    for (final raw in tracks) {
      final row = DownloadedTrack.tryFromJson(raw);
      if (row != null) _byId[row.trackId] = row;
    }
  }
}

/// App-wide access to the download index.
class DownloadsStore extends ChangeNotifier {
  DownloadsStore._();

  static final DownloadsStore instance = DownloadsStore._();

  final DownloadsIndex _index = DownloadsIndex();

  File? _file;
  bool _loaded = false;

  bool get isLoaded => _loaded;
  int get length => _index.length;
  int get totalBytes => _index.totalBytes;
  List<DownloadedTrack> get all => _index.all;
  DownloadedTrack? operator [](String trackId) => _index[trackId];

  /// Absolute path of a downloaded track, or null when it is not on this device.
  ///
  /// Synchronous on purpose: audio sources are built in synchronous code.
  String? audioPathFor(String trackId) {
    if (!_loaded) return null;
    final path = _index.audioPathFor(trackId);
    if (path == null) return null;
    // Guard against a file the OS removed behind our back: never hand a
    // non-existent path to the player, fall back to streaming instead.
    return File(path).existsSync() ? path : null;
  }

  bool isDownloaded(String trackId) => audioPathFor(trackId) != null;

  /// Loads the sidecar once. Safe to call more than once.
  ///
  /// Any failure leaves an empty index rather than propagating: a missing or
  /// damaged download list must never stop the app from starting.
  Future<void> initialize() async {
    if (_loaded) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final downloads = Directory('${dir.path}${Platform.pathSeparator}downloads');
      if (!await downloads.exists()) {
        await downloads.create(recursive: true);
      }
      _file = File('${downloads.path}${Platform.pathSeparator}index.json');
      if (await _file!.exists()) {
        final text = await _file!.readAsString();
        _index.loadJson(text.trim().isEmpty ? null : jsonDecode(text));
      }
      // Files the OS reclaimed are not downloads any more.
      final gone = _index.pruneMissingFiles();
      _loaded = true;
      if (gone.isNotEmpty) {
        await _persist();
      }
    } catch (error) {
      _loaded = true;
      debugPrint('[downloads] index unavailable: $error');
    }
    notifyListeners();
  }

  /// Directory that holds the audio files and covers.
  Future<Directory> downloadsDirectory() async {
    final dir = await getApplicationSupportDirectory();
    final downloads = Directory('${dir.path}${Platform.pathSeparator}downloads');
    if (!await downloads.exists()) {
      await downloads.create(recursive: true);
    }
    return downloads;
  }

  Future<void> upsert(DownloadedTrack row) async {
    _index.upsert(row);
    notifyListeners();
    await _persist();
  }

  /// Removes the entry and deletes its files. Never throws on a missing file.
  Future<void> remove(String trackId) async {
    final row = _index[trackId];
    _index.remove(trackId);
    notifyListeners();
    if (row != null) {
      for (final path in [row.audioPath, row.coverPath]) {
        if (path == null || path.isEmpty) continue;
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
        } catch (error) {
          debugPrint('[downloads] could not delete $path: $error');
        }
      }
    }
    await _persist();
  }

  /// Re-reads the folder after an external change (e.g. an interrupted write).
  Future<void> refresh() async {
    _loaded = false;
    await initialize();
  }

  Future<void> _persist() async {
    final file = _file;
    if (file == null) return;
    try {
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(_index.toJson()), flush: true);
      // Atomic replace: a crash leaves either the old or the new file.
      await temp.rename(file.path);
    } catch (error) {
      debugPrint('[downloads] could not save index: $error');
    }
  }
}
