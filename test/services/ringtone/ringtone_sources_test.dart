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

  group('the ringtone sheet is wired to both keys (item 25)', () {
    final source = File(
      'lib/modules/player/ringtone_options.dart',
    ).readAsStringSync();

    test('the sheet asks the server for both ringtone files', () {
      expect(
        source.contains('fetchRingtoneSources'),
        isTrue,
        reason: 'without this the window picker never sees the full-length MP3',
      );
      expect(
        source.contains('sources.source'),
        isTrue,
        reason: 'the full-length source must reach the window picker',
      );
      expect(
        source.contains('sources.clip'),
        isTrue,
        reason: '"Use available ringtone" must keep using the short clip',
      );
    });

    test('the custom window is cut from the whole-song path', () {
      expect(
        source.contains('setCustomFromStoragePath(\n                      windowPath,'),
        isTrue,
        reason: 'the cut must be taken from the full-length source, not the '
            'short clip',
      );
      expect(
        source.contains('inspectSource(windowPath)'),
        isTrue,
        reason: 'the measured duration must describe the file being cut',
      );
    });

    test('the play / adjust / replay loop exists', () {
      expect(
        source.contains('RingtonePreview'),
        isTrue,
        reason: 'the owner asked to preview, adjust and preview again',
      );
      expect(
        source.contains('Preview this piece'),
        isTrue,
        reason: 'the audition must be reachable from the sheet',
      );
      expect(
        source.contains('stopPreviewIfPlaying();'),
        isTrue,
        reason: 'changing the window must stop the preview of the old one',
      );
    });

    test('the 25-30 second rule is still the slider bounds', () {
      expect(source.contains('RingtoneRules.minDurationMs / 1000'), isTrue);
      expect(source.contains('RingtoneRules.maxDurationMs / 1000'), isTrue);
    });
  });
}
