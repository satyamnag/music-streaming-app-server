/// One track the listener saved for offline listening.
///
/// Deliberately a plain data object with hand-written JSON: the download index
/// lives in a sidecar file, not in the Drift schema, so adding this feature does
/// not touch the database, its migrations or its generated code. Losing the
/// index can never lose the audio - the files sit next to it in the same folder,
/// and a stale index entry is dropped the moment its file is missing.
library;

/// Where a downloaded track lives on this device.
class DownloadedTrack {
  /// The catalogue id (`SangeetTrackObject.id`).
  final String trackId;

  /// Absolute path of the downloaded audio file.
  final String audioPath;

  /// Absolute path of the saved cover, when the track had one and it downloaded.
  final String? coverPath;

  final String title;
  final int durationMs;

  /// Size of the audio file in bytes, for the "N MB" line in the Library.
  final int bytes;

  final DateTime downloadedAt;

  /// The catalogue object at download time, serialised.
  ///
  /// Kept so the Library can rebuild a playable [SangeetTrackObject] without the
  /// network: an offline listener must be able to start a downloaded song with
  /// the catalogue server unreachable. Treated as opaque data - if a future
  /// catalogue shape cannot be parsed, the row still renders and still plays
  /// through its file path.
  final Map<String, dynamic> trackJson;

  const DownloadedTrack({
    required this.trackId,
    required this.audioPath,
    required this.title,
    required this.durationMs,
    required this.bytes,
    required this.downloadedAt,
    required this.trackJson,
    this.coverPath,
  });

  bool get hasCover => (coverPath ?? '').isNotEmpty;

  DownloadedTrack copyWith({String? coverPath, int? bytes}) {
    return DownloadedTrack(
      trackId: trackId,
      audioPath: audioPath,
      coverPath: coverPath ?? this.coverPath,
      title: title,
      durationMs: durationMs,
      bytes: bytes ?? this.bytes,
      downloadedAt: downloadedAt,
      trackJson: trackJson,
    );
  }

  Map<String, dynamic> toJson() => {
        'trackId': trackId,
        'audioPath': audioPath,
        if (coverPath != null) 'coverPath': coverPath,
        'title': title,
        'durationMs': durationMs,
        'bytes': bytes,
        'downloadedAt': downloadedAt.toIso8601String(),
        'trackJson': trackJson,
      };

  /// Parses one record, or returns null when the record is unusable.
  ///
  /// Every field is validated rather than cast: this data comes from a file that
  /// an older build, a partial write or a user with root could have edited, and a
  /// malformed entry must cost that one row, never the whole Library.
  static DownloadedTrack? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = raw.cast<Object?, Object?>();
    final trackId = map['trackId']?.toString() ?? '';
    final audioPath = map['audioPath']?.toString() ?? '';
    if (trackId.isEmpty || audioPath.isEmpty) return null;
    final json = map['trackJson'];
    return DownloadedTrack(
      trackId: trackId,
      audioPath: audioPath,
      coverPath: map['coverPath']?.toString(),
      title: map['title']?.toString() ?? 'Untitled',
      durationMs: _asInt(map['durationMs']),
      bytes: _asInt(map['bytes']),
      downloadedAt:
          DateTime.tryParse(map['downloadedAt']?.toString() ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0),
      trackJson: json is Map ? json.cast<String, dynamic>() : <String, dynamic>{},
    );
  }

  static int _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}
