// The ordering rule behind item 9: the admin sequences a "<Language> Songs" shelf
// and the app must show that sequence while leaving every unordered language
// exactly as it was.
//
// The rule is one pure function (`orderLanguageTracks`), so it is pinned here
// instead of being inferred from a rendered shelf.
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/provider/home_tracks/home_tracks.dart';

SangeetTrackObject _track(String id, String name) {
  return SangeetTrackObject.full(
    id: id,
    name: name,
    externalUri: '',
    artists: const <SangeetSimpleArtistObject>[],
    album: SangeetSimpleAlbumObject(
      id: 'a1',
      name: 'Album',
      externalUri: '',
      artists: const <SangeetSimpleArtistObject>[],
      albumType: SangeetAlbumType.album,
    ),
    durationMs: 1000,
    isrc: '',
    explicit: false,
  );
}

void main() {
  final a = _track('a', 'Aaa');
  final b = _track('b', 'Bbb');
  final c = _track('c', 'Ccc');
  final d = _track('d', 'Ddd');
  // Deliberately NOT in alphabetical order of play count, so a pass cannot be a
  // coincidence of the tie-breakers.
  final counts = {'a': 5, 'b': 90, 'c': 40, 'd': 1};

  test('no saved order keeps the play-count order exactly as before', () {
    final ordered = orderLanguageTracks([a, b, c, d], counts, const []);
    expect(ordered.map((t) => t.id).toList(), ['b', 'c', 'a', 'd']);
  });

  test('the admin sequence comes first, in the admin order', () {
    final ordered = orderLanguageTracks([a, b, c, d], counts, ['d', 'a']);
    expect(
      ordered.map((t) => t.id).toList(),
      ['d', 'a', 'b', 'c'],
      reason: 'saved ids lead in their saved order; the rest keep play counts',
    );
  });

  test('a partially sequenced language appends the untouched tracks', () {
    final ordered = orderLanguageTracks([a, b, c, d], counts, ['c']);
    expect(ordered.map((t) => t.id).toList(), ['c', 'b', 'a', 'd']);
  });

  test('ids that are not in this language are ignored, never inserted', () {
    final ordered = orderLanguageTracks(
      [a, b],
      counts,
      ['ghost', 'b', 'also-ghost'],
    );
    expect(
      ordered.map((t) => t.id).toList(),
      ['b', 'a'],
      reason: 'an id that is not a member must not appear or push others out',
    );
  });

  test('the admin order wins over play count, which is the whole point', () {
    final ordered = orderLanguageTracks([a, b], counts, ['a', 'b']);
    expect(
      ordered.map((t) => t.id).toList(),
      ['a', 'b'],
      reason: 'a low-play track the admin placed first must stay first',
    );
  });

  test('an empty language list is safe', () {
    expect(orderLanguageTracks(const [], counts, ['a']), isEmpty);
  });
}
