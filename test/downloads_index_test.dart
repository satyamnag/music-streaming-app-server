// Tests for the offline download index.
//
// The index is the only thing that decides "is this track available offline", so
// these assertions cover the three failure modes that would matter to a listener:
// a corrupt index file, an entry whose audio the OS reclaimed, and a record
// written by an older or newer build.
//
// Run: flutter test test/downloads_index_test.dart
import 'package:flutter_test/flutter_test.dart';

import 'package:sangeet/services/downloads/downloaded_track.dart';
import 'package:sangeet/services/downloads/downloads_store.dart';

DownloadedTrack row(
  String id, {
  String path = '/tmp/a.audio',
  int bytes = 100,
  int minutesAgo = 0,
}) {
  return DownloadedTrack(
    trackId: id,
    audioPath: path,
    title: 'Title $id',
    durationMs: 200000,
    bytes: bytes,
    downloadedAt: DateTime.now().subtract(Duration(minutes: minutesAgo)),
    trackJson: const {'id': 'x'},
    coverPath: '/tmp/a.cover',
  );
}

void main() {
  group('DownloadsIndex', () {
    test('starts empty and reports nothing downloaded', () {
      final index = DownloadsIndex();
      expect(index.length, 0);
      expect(index.audioPathFor('t1'), isNull);
      expect(index.all, isEmpty);
      expect(index.totalBytes, 0);
    });

    test('upsert, lookup and remove behave as a map', () {
      final index = DownloadsIndex()
        ..upsert(row('t1'))
        ..upsert(row('t2'));

      expect(index.length, 2);
      expect(index.audioPathFor('t1'), '/tmp/a.audio');
      expect(index.contains('t2'), isTrue);
      expect(index.totalBytes, 200);

      expect(index.remove('t1'), isTrue);
      expect(index.remove('t1'), isFalse, reason: 'removing twice is a no-op');
      expect(index.length, 1);
    });

    test('all() is newest first', () {
      final index = DownloadsIndex()
        ..upsert(row('old', minutesAgo: 60))
        ..upsert(row('new', minutesAgo: 1))
        ..upsert(row('middle', minutesAgo: 10));

      expect(index.all.map((row) => row.trackId), ['new', 'middle', 'old']);
    });

    test('pruneMissingFiles drops entries whose audio is gone', () {
      final index = DownloadsIndex()
        ..upsert(row('present', path: '/keep.audio'))
        ..upsert(row('reclaimed', path: '/gone.audio'));

      final removed = index.pruneMissingFiles(exists: (path) => path == '/keep.audio');

      expect(removed, ['reclaimed']);
      expect(index.contains('reclaimed'), isFalse);
      expect(index.audioPathFor('present'), '/keep.audio');
    });
  });

  group('persistence', () {
    test('a saved index round-trips through JSON', () {
      final original = DownloadsIndex()
        ..upsert(row('t1', bytes: 1234))
        ..upsert(row('t2', path: '/tmp/b.audio', bytes: 99));

      final restored = DownloadsIndex()..loadJson(original.toJson());

      expect(restored.length, 2);
      expect(restored.audioPathFor('t2'), '/tmp/b.audio');
      expect(restored['t1']!.bytes, 1234);
      expect(restored['t1']!.title, 'Title t1');
      expect(restored['t1']!.hasCover, isTrue);
    });

    test('a corrupt file yields an empty index instead of throwing', () {
      for (final junk in <Object?>[null, 'not json', 42, <String, dynamic>{}, {'tracks': 'x'}, {'tracks': [1, null, 'x']}]) {
        final index = DownloadsIndex()..loadJson(junk);
        expect(index.length, 0, reason: 'junk: $junk');
      }
    });

    test('one malformed record does not discard its healthy neighbours', () {
      final index = DownloadsIndex()
        ..loadJson({
          'version': 1,
          'tracks': [
            {'trackId': 'good', 'audioPath': '/a.audio', 'title': 'A', 'bytes': 1},
            {'trackId': '', 'audioPath': '/bad.audio'},
            {'trackId': 'noPath'},
            'not-a-map',
          ],
        });

      expect(index.length, 1);
      expect(index.contains('good'), isTrue);
    });

    test('numeric fields survive stringly-typed values', () {
      final parsed = DownloadedTrack.tryFromJson({
        'trackId': 't1',
        'audioPath': '/a.audio',
        'title': 'A',
        'durationMs': '215000',
        'bytes': 3.0,
        'downloadedAt': '2026-01-01T00:00:00.000Z',
      });

      expect(parsed, isNotNull);
      expect(parsed!.durationMs, 215000);
      expect(parsed.bytes, 3);
      expect(parsed.downloadedAt.toUtc().year, 2026);
    });
  });
}
