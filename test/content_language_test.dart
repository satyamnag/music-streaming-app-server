// Guards the content-language feature: the filter rule, the storage, and the
// "never blank the home screen" fallback.
//
// The widget flow (the picker dialog) is verified on a device; these cover the
// logic that must hold whatever the UI does, including the cases no manual pass
// would try: a stored language that no longer exists in the catalogue, mixed
// casing, and local files with no language at all.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/modules/home/sections/content_language_picker.dart';
import 'package:sangeet/provider/content_language/content_language_provider.dart';
import 'package:sangeet/services/kv_store/kv_store.dart';

// `SangeetTrackObject.full(...)` is a factory on the UNION type and returns
// `SangeetTrackObject`; the runtime variant is still `SangeetFullTrackObject`,
// which is what `contentLanguageOf` type-checks for.
SangeetTrackObject _track(String id, String? language) {
  return SangeetTrackObject.full(
    id: id,
    name: 'Track $id',
    externalUri: '',
    artists: const [],
    album: SangeetSimpleAlbumObject(
      id: 'a',
      name: 'Album',
      externalUri: '',
      artists: const [],
      albumType: SangeetAlbumType.album,
    ),
    durationMs: 1000,
    isrc: '',
    explicit: false,
    language: language,
  );
}

void main() {
  group('filterTracksByContentLanguage', () {
    final tracks = <SangeetTrackObject>[
      _track('1', 'Telugu'),
      _track('2', 'Telugu'),
      _track('3', 'Sanskrit'),
      _track('4', null),
    ];

    test('null means all languages - today\'s behaviour', () {
      expect(filterTracksByContentLanguage(tracks, null), tracks);
    });

    test('an empty string is treated as "all", not as "nothing"', () {
      expect(filterTracksByContentLanguage(tracks, '   '), tracks);
    });

    test('a language keeps only its tracks', () {
      final telugu = filterTracksByContentLanguage(tracks, 'Telugu');
      expect(telugu.map((t) => t.id), ['1', '2']);
    });

    test('matching ignores case and surrounding spaces', () {
      expect(
        filterTracksByContentLanguage(tracks, '  tElUgU ').map((t) => t.id),
        ['1', '2'],
      );
    });

    test('a track with no language is not shown under a chosen language', () {
      final sanskrit = filterTracksByContentLanguage(tracks, 'Sanskrit');
      expect(sanskrit.map((t) => t.id), ['3']);
    });

    test(
        'an unknown language falls back to EVERYTHING '
        'rather than blanking the home screen', () {
      // This is what happens when an admin renames a language, a track is deleted,
      // or an old preference survives a catalogue change. An empty home reads as a
      // broken app, so the filter yields to the full list.
      expect(filterTracksByContentLanguage(tracks, 'Klingon'), tracks);
    });

    test('an empty catalogue stays empty instead of throwing', () {
      expect(filterTracksByContentLanguage(<SangeetTrackObject>[], 'Telugu'), isEmpty);
    });
  });

  group('contentLanguageOf', () {
    test('reads the catalogue language of a full track', () {
      expect(contentLanguageOf(_track('1', 'Telugu')), 'Telugu');
    });

    test('a full track without a language reports null', () {
      expect(contentLanguageOf(_track('1', null)), isNull);
    });
  });

  group('the stored preference', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await KVStoreService.initialize();
    });

    test('starts unset, which means all languages', () {
      expect(KVStoreService.contentLanguage, isNull);
      expect(KVStoreService.contentLanguageDecided, isFalse);
    });

    test('stores and reads a language', () async {
      await KVStoreService.setContentLanguage('Telugu');
      expect(KVStoreService.contentLanguage, 'Telugu');
    });

    test('clearing returns to "all languages" instead of storing a blank', () async {
      await KVStoreService.setContentLanguage('Telugu');
      await KVStoreService.setContentLanguage(null);
      expect(KVStoreService.contentLanguage, isNull);
    });

    test('a blank string is normalised to null', () async {
      await KVStoreService.setContentLanguage('   ');
      expect(KVStoreService.contentLanguage, isNull);
    });

    test('"decided" is separate from the value, so "All" is not "never asked"',
        () async {
      await KVStoreService.setContentLanguage(null);
      await KVStoreService.setContentLanguageDecided(true);
      expect(KVStoreService.contentLanguage, isNull);
      expect(KVStoreService.contentLanguageDecided, isTrue);
    });
  });

  group('native labels', () {
    test('known languages get their own script', () {
      expect(nativeLabelFor('Telugu'), 'తెలుగు');
      expect(nativeLabelFor('telugu'), 'తెలుగు');
      expect(nativeLabelFor('Sanskrit'), 'संस्कृतम्');
    });

    test('an unmapped language still renders, with one label', () {
      expect(nativeLabelFor('Tulu'), 'Tulu');
    });
  });
}
