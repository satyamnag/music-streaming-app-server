// The track model must CARRY the ringtone object key.
//
// `tracks.ringtone_storage_path` has been served by the API since migration
// 019, but the model never declared the field, so `fromJson` dropped it and the
// player's dynamic read always failed - which hid the ringtone action for every
// track. This test is the regression guard for that: if the field disappears
// from the model again, the action silently disappears from the player, and
// nothing else in the suite would notice.
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/models/metadata/metadata.dart';

Map<String, dynamic> trackJson({String? ringtoneStoragePath, String status = 'free'}) => {
      'runtimeType': 'full',
      'id': 'track-1',
      'name': 'Song',
      'externalUri': '',
      'artists': const <Map<String, dynamic>>[],
      'album': {
        'id': 'album-1',
        'name': 'Album',
        'externalUri': '',
        'artists': const <Map<String, dynamic>>[],
        'images': const <Map<String, dynamic>>[],
        'albumType': 'album',
        'releaseDate': '2024-01-01',
      },
      'durationMs': 200000,
      'isrc': '',
      'explicit': false,
      'status': status,
      if (ringtoneStoragePath != null)
        'ringtoneStoragePath': ringtoneStoragePath,
    };

void main() {
  test('ringtoneStoragePath survives fromJson', () {
    final track = SangeetTrackObject.fromJson(
      trackJson(ringtoneStoragePath: 'ringtones/Maa-Inti-Daivama.mp3'),
    );

    expect(track, isA<SangeetFullTrackObject>());
    expect(
      (track as SangeetFullTrackObject).ringtoneStoragePath,
      'ringtones/Maa-Inti-Daivama.mp3',
    );
  });

  test('a track without a ringtone keeps a null path', () {
    final track =
        SangeetTrackObject.fromJson(trackJson()) as SangeetFullTrackObject;
    expect(track.ringtoneStoragePath, isNull);
  });

  test('the field round-trips through toJson', () {
    final track = SangeetTrackObject.fromJson(
      trackJson(ringtoneStoragePath: 'ringtones/song.mp3'),
    );
    expect(
      track.toJson()['ringtoneStoragePath'],
      'ringtones/song.mp3',
    );
  });

  test('the track tier still arrives alongside it', () {
    // The ringtone rule depends on `status`, so the two must travel together.
    final free =
        SangeetTrackObject.fromJson(trackJson(ringtoneStoragePath: 'a.mp3'))
            as SangeetFullTrackObject;
    final paid = SangeetTrackObject.fromJson(
      trackJson(ringtoneStoragePath: 'b.mp3', status: 'paid'),
    ) as SangeetFullTrackObject;

    expect(free.status, 'free');
    expect(paid.status, 'paid');
    expect(paid.ringtoneStoragePath, 'b.mp3');
  });
}
