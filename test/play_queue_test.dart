// Tests for the listening-event queue (lib/services/sync/play_queue.dart).
//
// These pin the three properties a sync queue must have: an event is never
// counted twice, a failed upload never loses events, and a corrupt file never
// throws.
//
// Run: flutter test test/play_queue_test.dart
import 'package:flutter_test/flutter_test.dart';

import 'package:sangeet/services/sync/play_queue.dart';

PlayEvent event(String id, {int minutesAgo = 0}) => PlayEvent(
      playId: id,
      trackId: 'track-$id',
      playedAt: DateTime.now().subtract(Duration(minutes: minutesAgo)),
      seconds: 12.5,
      completed: false,
    );

void main() {
  group('PlayQueue', () {
    test('starts empty', () {
      final queue = PlayQueue();
      expect(queue.isEmpty, isTrue);
      expect(queue.length, 0);
      expect(queue.peek(10), isEmpty);
    });

    test('adds events in order', () {
      final queue = PlayQueue()
        ..add(event('a'))
        ..add(event('b'));

      expect(queue.events.map((e) => e.playId), ['a', 'b']);
    });

    test('ignores a duplicate id (a retry or a double hook)', () {
      final queue = PlayQueue();
      expect(queue.add(event('a')), isTrue);
      expect(queue.add(event('a')), isFalse);
      expect(queue.length, 1);
    });

    test('peek does not remove; confirm does', () {
      final queue = PlayQueue()
        ..add(event('a'))
        ..add(event('b'))
        ..add(event('c'));

      expect(queue.peek(2).map((e) => e.playId), ['a', 'b']);
      expect(queue.length, 3, reason: 'peek must not delete');

      queue.confirm(['a', 'b']);
      expect(queue.length, 1);
      expect(queue.events.single.playId, 'c');

      // Confirming an unknown id is harmless.
      queue.confirm(['zzz']);
      expect(queue.length, 1);
    });

    test('a failed upload keeps every event queued', () {
      final queue = PlayQueue()
        ..add(event('a'))
        ..add(event('b'));

      final batch = queue.peek(200);
      expect(batch.length, 2);
      // The caller never confirms, which is what a network failure looks like.
      expect(queue.length, 2);
    });

    test('drops the oldest events beyond the cap', () {
      final queue = PlayQueue();
      for (var i = 0; i < PlayQueue.maxEvents + 5; i++) {
        queue.add(event('p$i'));
      }
      expect(queue.length, PlayQueue.maxEvents);
      expect(queue.events.first.playId, 'p5', reason: 'the oldest five were dropped');
    });

    test('peek is bounded by the limit and tolerates zero/negative', () {
      final queue = PlayQueue()
        ..add(event('a'))
        ..add(event('b'));
      expect(queue.peek(1).length, 1);
      expect(queue.peek(0), isEmpty);
      expect(queue.peek(-3), isEmpty);
    });
  });

  group('persistence', () {
    test('round-trips through JSON', () {
      final queue = PlayQueue()
        ..add(event('a'))
        ..add(event('b'));

      final restored = PlayQueue()..loadJson(queue.toJson());
      expect(restored.length, 2);
      expect(restored.events.first.trackId, 'track-a');
      expect(restored.events.first.seconds, 12.5);
    });

    test('a corrupt file yields an empty queue instead of throwing', () {
      for (final junk in <Object?>[null, 'nope', 7, <String, dynamic>{}, {'events': 'x'}, {'events': [1, null, 'x']}]) {
        final queue = PlayQueue()..loadJson(junk);
        expect(queue.length, 0, reason: 'junk: $junk');
      }
    });

    test('one malformed record does not discard its neighbours', () {
      final queue = PlayQueue()
        ..loadJson({
          'version': 1,
          'events': [
            {'playId': 'good', 'trackId': 't1', 'playedAt': '2026-01-01T00:00:00.000Z'},
            {'playId': '', 'trackId': 't2'},
            {'playId': 'noTrack'},
            'not-a-map',
          ],
        });

      expect(queue.length, 1);
      expect(queue.events.single.playId, 'good');
    });

    test('stringly-typed numbers and missing fields are tolerated', () {
      final parsed = PlayEvent.tryFromJson({
        'playId': 'p1',
        'trackId': 't1',
        'playedAt': 'not-a-date',
        'seconds': '30',
        'completed': 'true',
      });
      expect(parsed, isNotNull);
      expect(parsed!.seconds, 30);
      expect(parsed.completed, isFalse, reason: 'only a real true counts');
      expect(parsed.playedAt, isA<DateTime>());
    });
  });
}
