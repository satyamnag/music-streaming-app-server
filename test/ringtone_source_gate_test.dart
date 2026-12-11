// The custom-ringtone gate (owner instruction, 2026-12-11 - "Option A").
//
// The player decides whether to show "Add Ringtone" synchronously, from the track it
// already has. That only works if the FULL-LENGTH source key reaches the app:
//
//   1. `_trackListColumns` must SELECT `ringtone_source_storage_path`;
//   2. `_trackToJson` must MAP it to `ringtoneSourceStoragePath`;
//   3. the model must DECLARE the field, or `fromJson` silently drops it (the exact
//      bug the neighbouring comment records for `ringtoneStoragePath`);
//   4. the button must treat EITHER key as available.
//
// Steps 1-4 are asserted here, and step 3 is proven at RUNTIME as well - a payload
// field that the generated code forgets would pass a source grep but fail this.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/models/metadata/metadata.dart';

SangeetSimpleAlbumObject _album() => SangeetSimpleAlbumObject(
      id: 'album-1',
      name: 'Album',
      externalUri: 'https://example.test/album-1',
      artists: const [],
      images: const [],
      albumType: SangeetAlbumType.album,
      releaseDate: '2026-12-01',
    );

void main() {
  serverFallbackTests();

  group('the model carries the full-length ringtone source', () {
    test('the constructor keeps it', () {
      // .full returns the union type; the fields live on the full variant.
      final track = SangeetTrackObject.full(
        id: 't1',
        name: 'Track',
        externalUri: 'https://example.test/t1',
        artists: const [],
        durationMs: 1000,
        isrc: 'ISRC1',
        explicit: false,
        album: _album(),
        ringtoneStoragePath: 'clips/t1.mp3',
        ringtoneSourceStoragePath: 'sources/t1.mp3',
      ) as SangeetFullTrackObject;

      // Both keys survive construction; without the declaration this is a compile
      // error, which is the point.
      expect(track.ringtoneStoragePath, 'clips/t1.mp3');
      expect(track.ringtoneSourceStoragePath, 'sources/t1.mp3');
    });

    test('fromJson keeps it - the generated code really declares it', () {
      // This is the guard the model's own comment describes: a payload field the
      // model does not declare is dropped silently, and the UI then behaves as if
      // the track has no ringtone at all.
      final track = SangeetFullTrackObject.fromJson({
        'id': 't2',
        'name': 'Track 2',
        'externalUri': 'https://example.test/t2',
        'artists': const [],
        'durationMs': 1000,
        'isrc': 'ISRC2',
        'explicit': false,
        'album': {
          'id': 'album-2',
          'name': 'Album',
          'externalUri': 'https://example.test/album-2',
          'artists': const [],
          'images': const [],
          'albumType': 'album',
          'releaseDate': '2026-12-01',
        },
        'ringtoneSourceStoragePath': 'sources/t2.mp3',
      });

      expect(track.ringtoneSourceStoragePath, 'sources/t2.mp3');
    });

    test('toJson keeps it too, so the value survives the download snapshot', () {
      final track = SangeetTrackObject.full(
        id: 't3',
        name: 'Track 3',
        externalUri: 'https://example.test/t3',
        artists: const [],
        durationMs: 1000,
        isrc: 'ISRC3',
        explicit: false,
        album: _album(),
        ringtoneSourceStoragePath: 'sources/t3.mp3',
      ) as SangeetFullTrackObject;

      expect(
        track.toJson()['ringtoneSourceStoragePath'],
        'sources/t3.mp3',
      );
    });
  });

  group('the payload carries it', () {
    final route = File(
      'lib/provider/server/routes/supabase_data.dart',
    ).readAsStringSync();

    test('the list columns select the full-length key', () {
      expect(route.contains('ringtone_source_storage_path'), isTrue);
      // It must be part of the LIST columns, not only the per-track fetch: the
      // button reads the track it already has and cannot wait for a round trip.
      final list = route.substring(
        route.indexOf('const _trackListColumns'),
        route.indexOf(';', route.indexOf('const _trackListColumns')),
      );
      expect(list.contains('ringtone_source_storage_path'), isTrue);
    });

    test('_trackToJson maps it to the model key', () {
      expect(
        route.contains("'ringtoneSourceStoragePath': t['ringtone_source_storage_path']"),
        isTrue,
      );
    });
  });

  group('the button treats EITHER key as available', () {
    final button = File(
      'lib/modules/player/ringtone_action_button.dart',
    ).readAsStringSync();

    test('the availability no longer requires the short clip', () {
      // The builder works from the full-length source, so a track with a source and
      // no clip must still offer the action.
      expect(button.contains('ringtoneSourceStoragePath'), isTrue);
      expect(
        button.contains('(storagePath != null || serverSaysAvailable)'),
        isTrue,
        reason: 'storagePath is now source-else-clip',
      );
    });

    test('the full-length source is preferred over the clip', () {
      final source = button.indexOf('track.ringtoneSourceStoragePath');
      final clip = button.indexOf('track.ringtoneStoragePath');
      expect(source, greaterThan(0));
      expect(clip, greaterThan(source),
          reason: 'the builder cuts from the source, so it must win the ??');
    });
  });
}

// The server fallback (found on the device, 2026-12-11): a queue restored from a build
// that predates the model field carries tracks with `ringtoneSourceStoragePath` null,
// which left "Add Ringtone" greyed for a track that does have a full-length source
// (`Andala Hamsapai`: no clip, valid source, greyed action).
void serverFallbackTests() {
  final button = File(
    'lib/modules/player/ringtone_action_button.dart',
  ).readAsStringSync();
  final sources = File(
    'lib/services/ringtone/ringtone_sources.dart',
  ).readAsStringSync();

  test('the button asks the server when the model has no key', () {
    expect(button.contains('ringtoneServerAvailabilityProvider'), isTrue);
    expect(
      button.contains('storagePath != null || serverSaysAvailable'),
      isTrue,
      reason: 'the local key must stay authoritative when present',
    );
  });

  test('the fallback request is the bounded, never-throwing one', () {
    expect(sources.contains('final ringtoneServerAvailabilityProvider'), isTrue);
    expect(
      sources.contains('final sources = await fetchRingtoneSources(trackId);'),
      isTrue,
      reason: 'same endpoint the builder uses, so one cache not two',
    );
    expect(
      sources.contains('return sources.source != null;'),
      isTrue,
      reason: 'only a FULL-LENGTH source can make a custom ringtone',
    );
  });
}
