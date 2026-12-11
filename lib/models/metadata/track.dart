part of 'metadata.dart';

@freezed
class SangeetTrackObject with _$SangeetTrackObject {
  factory SangeetTrackObject.local({
    required String id,
    required String name,
    required String externalUri,
    @Default([]) List<SangeetSimpleArtistObject> artists,
    required SangeetSimpleAlbumObject album,
    required int durationMs,
    required String path,
  }) = SangeetLocalTrackObject;

  factory SangeetTrackObject.full({
    required String id,
    required String name,
    required String externalUri,
    @Default([]) List<SangeetSimpleArtistObject> artists,
    required SangeetSimpleAlbumObject album,
    required int durationMs,
    required String isrc,
    required bool explicit,
    @Default('free') String status,
    String? language,
    int? featuredOrder,
    String? karaokeStoragePath,
    /// R2 object key of this track's ringtone MP3 (`tracks.ringtone_storage_path`).
    ///
    /// A separate file from [karaokeStoragePath] and from the streamed `.opus`
    /// original, because Android's `RingtoneManager` cannot use `.opus`. Null
    /// means the track offers no ringtone, and the player hides the ringtone
    /// action for it.
    ///
    /// THIS FIELD MUST STAY ON THE MODEL. The server payload has carried
    /// `ringtoneStoragePath` since migration 019, but the model never declared
    /// it, so `fromJson` silently dropped it and the player's dynamic read threw
    /// (and was swallowed) - which hid the ringtone action for every track.
    String? ringtoneStoragePath,
    /// R2 object key of the track's FULL-LENGTH ringtone source
    /// (`tracks.ringtone_source_storage_path`, migration 066).
    ///
    /// This is the file the custom-ringtone builder cuts a 25-30 second window from.
    /// Since the ready-made clip can no longer be set on its own (owner,
    /// 2026-12-09) it is this field - not [ringtoneStoragePath] - that says whether a
    /// ringtone can be made for the track at all.
    ///
    /// Declared here for the reason the comment above records: a payload field the
    /// model does not declare is silently dropped by `fromJson`, and the UI then
    /// behaves as if the track has no ringtone. The player reads it to decide whether
    /// to show the ringtone action, so it has to exist on the model AND in the list
    /// payload (`_trackListColumns`).
    String? ringtoneSourceStoragePath,
    String? plainLyrics,
    String? plainLyricsEn,
    String? plainLyricsHi,
    String? plainLyricsEnTr,
    String? plainLyricsHiTr,
    /// Admin-configurable card box background color (`#rrggbb`), or null to
    /// keep the app's default theme color.
    String? cardBgColor,
    /// Admin-configurable card text color (`#rrggbb`), or null for the default.
    String? cardTextColor,
    /// Admin-configurable background color (`#rrggbb`) for the MINI PLAYER while
    /// this track is the active one, or null to keep the theme's own surface.
    ///
    /// Separate from [cardBgColor] on purpose: the card colour is the tile the
    /// track sits on in a grid or shelf, this is the bar at the bottom of the
    /// screen while it plays, and a track can reasonably want one but not the
    /// other.
    String? miniplayerBgColor,
    /// Admin-authored comma-separated tags (e.g. "ganesha, vinayaka"). Used by
    /// the home "Specials" shelves to group tracks by deity/theme.
    String? tags,
  }) = SangeetFullTrackObject;

  factory SangeetTrackObject.localTrackFromFile(
    File file, {
    Metadata? metadata,
    String? art,
  }) {
    return SangeetLocalTrackObject(
      id: file.absolute.path,
      name: metadata?.title ?? basenameWithoutExtension(file.path),
      externalUri: "file://${file.absolute.path}",
      artists: metadata?.artist?.split(",").map((a) {
            return SangeetSimpleArtistObject(
              id: a.trim(),
              name: a.trim(),
              externalUri: "file://${file.absolute.path}",
            );
          }).toList() ??
          [
            SangeetSimpleArtistObject(
              id: "unknown",
              name: "Unknown Artist",
              externalUri: "file://${file.absolute.path}",
            ),
          ],
      album: SangeetSimpleAlbumObject(
        albumType: SangeetAlbumType.album,
        id: metadata?.album ?? "unknown",
        name: metadata?.album ?? "Unknown Album",
        externalUri: "file://${file.absolute.path}",
        artists: [
          SangeetSimpleArtistObject(
            id: metadata?.albumArtist ?? "unknown",
            name: metadata?.albumArtist ?? "Unknown Artist",
            externalUri: "file://${file.absolute.path}",
          ),
        ],
        releaseDate:
            metadata?.year != null ? "${metadata!.year}-01-01" : "1970-01-01",
        images: [
          if (art != null)
            SangeetImageObject(
              url: art,
              width: 300,
              height: 300,
            ),
        ],
      ),
      durationMs: metadata?.durationMs?.toInt() ?? 0,
      path: file.path,
    );
  }

  factory SangeetTrackObject.fromJson(Map<String, dynamic> json) =>
      _$SangeetTrackObjectFromJson(
        json.containsKey("path")
            ? {...json, "runtimeType": "local"}
            : {...json, "runtimeType": "full"},
      );
}

extension AsMediaListSangeetTrackObject on Iterable<SangeetTrackObject> {
  List<SangeetMedia> asMediaList() {
    return map((track) => SangeetMedia(track)).toList();
  }
}

extension ToMetadataSangeetFullTrackObject on SangeetFullTrackObject {
  Metadata toMetadata({
    required int fileLength,
    Uint8List? imageBytes,
    String? mimeType,
  }) {
    return Metadata(
      title: name,
      artist: artists.map((a) => a.name).join(", "),
      album: album.name,
      albumArtist: artists.map((a) => a.name).join(", "),
      year: album.releaseDate == null
          ? 1970
          : DateTime.tryParse(album.releaseDate!)?.year ??
              int.tryParse(album.releaseDate!) ??
              1970,
      durationMs: durationMs.toDouble(),
      fileSize: BigInt.from(fileLength),
      picture: imageBytes != null
          ? Picture(
              data: imageBytes,
              mimeType: mimeType ??
                  lookupMimeType("", headerBytes: imageBytes) ??
                  "image/jpeg",
            )
          : null,
    );
  }
}
