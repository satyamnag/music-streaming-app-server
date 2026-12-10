import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/services/ringtone/ringtone_sources.dart';

/// Owner's round-5 item 25: a custom ringtone must be cut from any 25-30 second
/// piece of the WHOLE song, which needs the full-length MP3 (`source`) rather
/// than the short ready-made clip (`clip`). These tests pin the contract that
/// decides which file the window picker works on.
void main() {
  tearDown(() {
    ringtoneSourcesLoaderOverride = null;
  });

  group('RingtoneSources parsing', () {
    test('reads both object keys', () {
      final sources = RingtoneSources.fromJson({
        'clip': 'ringtones/daiva.mp3',
        'source': 'ringtone-sources/daiva-full.mp3',
      });

      expect(sources.clip, 'ringtones/daiva.mp3');
      expect(sources.source, 'ringtone-sources/daiva-full.mp3');
      expect(sources.isEmpty, isFalse);
    });

    test('a full-length source wins for window selection', () {
      final sources = RingtoneSources.fromJson({
        'clip': 'ringtones/short.mp3',
        'source': 'ringtone-sources/full.mp3',
      });

      expect(
        sources.windowPath,
        'ringtone-sources/full.mp3',
        reason: 'the whole song is what "any piece of the track" means',
      );
    });

    test('without a full-length source the short clip is used, as before', () {
      final sources = RingtoneSources.fromJson({'clip': 'ringtones/short.mp3'});

      expect(sources.source, isNull);
      expect(
        sources.windowPath,
        'ringtones/short.mp3',
        reason: 'a catalogue with no migration-066 uploads must behave exactly '
            'as it did before this feature',
      );
    });

    test('blank and missing values are absent, not empty strings', () {
      final sources = RingtoneSources.fromJson({'clip': '   ', 'source': null});

      expect(sources.clip, isNull);
      expect(sources.source, isNull);
      expect(sources.isEmpty, isTrue);
      expect(sources.windowPath, isNull);
    });

    test('a malformed reply is empty rather than an exception', () {
      expect(RingtoneSources.fromJson(null).isEmpty, isTrue);
      expect(RingtoneSources.fromJson('not json').isEmpty, isTrue);
      expect(RingtoneSources.fromJson(<Object>[]).isEmpty, isTrue);
    });
  });

  group('fetchRingtoneSources', () {
    test('an empty track id never reaches the network', () async {
      var called = false;
      ringtoneSourcesLoaderOverride = (_) async {
        called = true;
        return RingtoneSources.empty;
      };

      final sources = await fetchRingtoneSources('   ');

      expect(sources.isEmpty, isTrue);
      expect(
        called,
        isFalse,
        reason: 'the guard must short-circuit before the loader',
      );
    });

    test('a server reply is passed through', () async {
      ringtoneSourcesLoaderOverride = (trackId) async {
        expect(trackId, 'track-1');
        return RingtoneSources.fromJson({
          'clip': 'c.mp3',
          'source': 's.mp3',
        });
      };

      final sources = await fetchRingtoneSources('track-1');

      expect(sources.clip, 'c.mp3');
      expect(sources.source, 's.mp3');
    });
  });

  // Updated 2026-12-09: the owner REMOVED the ready-made ringtone, so the sheet is
  // now wired to the FULL-LENGTH source only. These assertions used to require
  // `sources.clip` and the "Use available ringtone" path; they now require the
  // opposite, so a regression that reintroduces the fixed clip fails here.
  group('the ringtone sheet builds only a custom window', () {
    final source = File(
      'lib/modules/player/ringtone_options.dart',
    ).readAsStringSync();

    test('the sheet still asks the server for the track''s files', () {
      expect(
        source.contains('fetchRingtoneSources'),
        isTrue,
        reason: 'without this the builder never sees the full-length MP3',
      );
      expect(
        source.contains('sources.source'),
        isTrue,
        reason: 'the full-length source must reach the builder',
      );
      expect(
        source.contains('sources.clip'),
        isFalse,
        reason: 'the ready-made clip was removed by the owner',
      );
    });

    test('the window is cut from the whole-song path', () {
      expect(
        source.contains('setCustomFromStoragePath('),
        isTrue,
        reason: 'the cut must be taken from the full-length source',
      );
      expect(
        source.contains('inspectSource(sourcePath)'),
        isTrue,
        reason: 'the measured duration must describe the file being cut',
      );
    });

    test('the play / adjust / replay loop exists', () {
      expect(source.contains('RingtonePreview'), isTrue);
      expect(source.contains('Preview this piece'), isTrue);
      expect(
        source.contains('preview.stop()'),
        isTrue,
        reason: 'changing the window must stop the preview of the old one',
      );
    });

    test('the 25-30 second rule still bounds the length', () {
      expect(source.contains('RingtoneRules.minDurationMs'), isTrue);
      expect(source.contains('seconds <= 30'), isTrue);
    });
  });
}
