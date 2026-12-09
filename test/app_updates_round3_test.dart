// Items covered by this file, each with the case that made it necessary:
//
//  * decimal listening hours on the My Bhakti screen (item 7),
//  * the shared-track link that must open the full-screen player after a fresh
//    install (item 4): the install referrer naming the track, and the web page
//    that hands the link over,
//  * the one-shot request queue that delivers such a link (item 4),
//  * the (i)-dialog fields coming from the admin (item 3), including the
//    migration-not-applied fallback.
//
// Everything here is pure logic: no player, no network, no database.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/collections/formatters.dart';
import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/provider/history/synced_stats.dart';
import 'package:sangeet/provider/track_info/track_info.dart';
import 'package:sangeet/services/pending_track_open.dart';
import 'package:sangeet/services/share/track_share.dart';

SangeetTrackObject _track({String id = 'track-1'}) {
  return SangeetTrackObject.full(
    id: id,
    name: 'Muddu Muddu Maatalatho',
    externalUri: '',
    artists: [
      SangeetSimpleArtistObject(id: 'a', name: 'Artist', externalUri: ''),
    ],
    album: SangeetSimpleAlbumObject(
      id: 'al',
      name: 'Album',
      externalUri: '',
      artists: const <SangeetSimpleArtistObject>[],
      albumType: SangeetAlbumType.album,
    ),
    durationMs: 263000,
    isrc: '',
    explicit: false,
  );
}

void main() {
  group('listening time is shown in decimal hours (item 7)', () {
    test('0 minutes is 0.0 h, not 0', () {
      expect(decimalHours(0), '0.0');
    });

    test('60 minutes is exactly 1.0 h', () {
      expect(decimalHours(60), '1.0');
    });

    test('90 minutes is 1.5 h', () {
      expect(decimalHours(90), '1.5');
    });

    test('108 minutes is 1.8 h - the case in the request', () {
      expect(decimalHours(108), '1.8');
    });

    test('large totals stay plain numbers, never abbreviated', () {
      // compactNumberFormatter would render 7200 as "7.2K", which loses the
      // meaning next to an "h" unit.
      expect(decimalHours(7200), '120.0');
    });
  });

  group('the shared-track link names the track (item 4)', () {
    test('the install link carries the track id in the referrer', () {
      final url = TrackShare.installUrlFor(_track(id: 'abc-123'));
      expect(url.contains('play.google.com/store/apps/details'), isTrue);
      expect(url.contains('id=${TrackShare.playStorePackageId}'), isTrue);
      // utm_term=<id>, percent-encoded, is what ReferrerBridge decodes and parses.
      expect(url.contains('referrer=utm_term%3Dabc-123'), isTrue,
          reason: 'a fresh install must learn WHICH track was shared, or it can '
              'only open the home screen');
    });

    test('the referrer is encoded, so the id cannot inject a parameter', () {
      final url = TrackShare.installUrlFor(_track(id: 'a&b=c'));
      expect(url.contains('referrer=utm_term%3Da%26b%3Dc'), isTrue);
      expect(url.split('referrer=').length, 2,
          reason: 'exactly one referrer parameter may reach Google Play');
    });

    test('the message carries the web track page and the install link', () {
      final message = TrackShare.messageFor(_track(id: 'web-1'));
      expect(message.contains('${TrackShare.webBaseUrl}/t/web-1'), isTrue);
      expect(message.contains('utm_term%3Dweb-1'), isTrue);
    });

    test('the web landing page for a shared track exists in the web app', () {
      // The message links to /t/<id>; without that route the recipient gets a
      // 404 instead of the app hand-off.
      final page = File(
        '../Soulful Bhakti Web App/app/(site)/t/[id]/page.tsx',
      );
      expect(page.existsSync(), isTrue,
          reason: 'the share message points at /t/<id>, so the web app must '
              'serve it');
    });
  });

  group('a queued track open is delivered exactly once (item 4)', () {
    setUp(() => PendingTrackOpen.instance.clear());

    test('a request with no deliverer is queued, not dropped', () {
      PendingTrackOpen.instance.detach();
      PendingTrackOpen.instance.request('t1');
      expect(PendingTrackOpen.instance.hasPending, isTrue);
      expect(PendingTrackOpen.instance.take(), 't1');
      expect(PendingTrackOpen.instance.hasPending, isFalse,
          reason: 'a delivered request must not replay');
    });

    test('attaching replays what was queued before the UI existed', () async {
      PendingTrackOpen.instance.detach();
      PendingTrackOpen.instance.request('cold-start-track');
      final delivered = <String>[];
      PendingTrackOpen.instance.attach((id) async => delivered.add(id));
      // attach() flushes asynchronously
      await Future<void>.delayed(Duration.zero);
      expect(delivered, ['cold-start-track']);
      PendingTrackOpen.instance.detach();
    });

    test('with a deliverer attached a request is delivered immediately', () async {
      final delivered = <String>[];
      PendingTrackOpen.instance.attach((id) async => delivered.add(id));
      PendingTrackOpen.instance.request('t2');
      await Future<void>.delayed(Duration.zero);
      expect(delivered, ['t2']);
      PendingTrackOpen.instance.detach();
    });

    test('an empty id is ignored rather than clearing a good request', () {
      PendingTrackOpen.instance.detach();
      PendingTrackOpen.instance.request('good');
      PendingTrackOpen.instance.request('   ');
      expect(PendingTrackOpen.instance.take(), 'good');
    });
  });

  group('the (i) dialog fields come from the admin (item 3)', () {
    test('every field is read as given', () {
      final info = TrackInfo.fromJson({
        'title': 'Muddu Muddu Maatalatho',
        'durationSeconds': 263,
        'releasedOn': '12 March 2025',
        'youtubeUrl': 'https://www.youtube.com/watch?v=abc',
        'channelName': 'Soulful Bhakti Telugu',
        'writer': 'Annamacharya',
        'composer': 'Dr. Sri Ramakantha Rao Chakalakonda',
        'createdAt': '2025-03-12T10:00:00+00:00',
      });

      expect(info!.durationSeconds, 263);
      expect(info.releasedOn, '12 March 2025');
      expect(info.channelName, 'Soulful Bhakti Telugu');
      expect(info.writer, 'Annamacharya');
      expect(info.composer, 'Dr. Sri Ramakantha Rao Chakalakonda');
    });

    test('blank and missing values become null, so no empty row is drawn', () {
      final info = TrackInfo.fromJson({
        'title': 'x',
        'releasedOn': '   ',
        'youtubeUrl': '',
        'writer': null,
      });

      expect(info!.releasedOn, isNull);
      expect(info.youtubeUrl, isNull);
      expect(info.writer, isNull);
      expect(info.channelName, isNull);
    });

    test('Released falls back to the upload date when the field is empty', () {
      final info = TrackInfo.fromJson({
        'title': 'x',
        'createdAt': '2025-03-12T10:00:00+00:00',
      });
      expect(info!.releasedDateLabel, '2025-03-12',
          reason: 'the dialog showed this before the field existed, so it must '
              'keep showing something');

      final withField = TrackInfo.fromJson({
        'title': 'x',
        'releasedOn': 'Diwali 2024',
        'createdAt': '2025-03-12T10:00:00+00:00',
      });
      expect(withField!.releasedDateLabel, 'Diwali 2024',
          reason: 'an admin value must win over the upload date');
    });

    test('a response with no track-info columns still parses', () {
      // This is what the endpoint returns before migration 059 is applied: the
      // track exists, the five fields are simply absent.
      final info = TrackInfo.fromJson({
        'id': 't',
        'title': 'Only the basics',
        'durationSeconds': 100,
        'createdAt': '2025-01-01T00:00:00Z',
        'releasedOn': null,
        'youtubeUrl': null,
        'channelName': null,
        'writer': null,
        'composer': null,
      });
      expect(info, isNotNull);
      expect(info!.title, 'Only the basics');
      expect(info.writer, isNull);
    });

    test('a non-map body is not treated as info', () {
      expect(TrackInfo.fromJson(null), isNull);
      expect(TrackInfo.fromJson('nope'), isNull);
    });
  });

  group('the account totals shown on My Bhakti (item 2)', () {
    test('they parse from the API shape', () {
      final stats = SyncedListeningStats.fromJson({
        'totalPlays': 42,
        'totalSeconds': 12240,
        'distinctTracks': 12,
        'activeDays': 7,
        'currentStreak': 3,
        'lastPlayedAt': '2026-12-01T10:00:00Z',
      });

      expect(stats!.totalPlays, 42);
      expect(stats.distinctTracks, 12);
      // 12240 s is 3.4 h, which is what the card prints.
      expect(stats.hours.toStringAsFixed(1), '3.4');
      expect(stats.currentStreak, 3);
      expect(stats.lastPlayedAt, isNotNull);
    });

    test('missing or malformed numbers degrade to zero, never throw', () {
      final stats = SyncedListeningStats.fromJson({
        'totalPlays': 'not a number',
        'totalSeconds': null,
      });
      expect(stats!.totalPlays, 0);
      expect(stats.totalSeconds, 0);
    });

    test('a null response hides the card instead of showing zeros', () {
      expect(SyncedListeningStats.fromJson(null), isNull);
    });
  });
}
