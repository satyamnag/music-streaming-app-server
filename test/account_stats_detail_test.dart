// Item 20 (My Bhakti from the account): the parser for /api/me/stats/detail.
//
// The screen must never break because the account sent something unexpected, so the
// rule is: a non-map means "nothing to contribute", missing numbers mean 0, negatives
// are clamped, and rows without their key are skipped rather than rendered blank.
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/services/sync/user_data_api.dart';

void main() {
  test('a full body is parsed field by field', () {
    final detail = parseStatsDetail({
      'totalPlays': 120,
      'totalSeconds': 7200,
      'distinctTracks': 45,
      'activeDays': 7,
      'daily': [
        {'date': '2026-12-01', 'plays': 3, 'seconds': 180},
        {'date': '2026-12-02', 'plays': 5, 'seconds': 300},
      ],
      'topTracks': [
        {'trackId': 't1', 'plays': 9, 'seconds': 540},
      ],
    })!;

    expect(detail.totalPlays, 120);
    expect(detail.totalSeconds, 7200);
    expect(detail.distinctTracks, 45);
    expect(detail.activeDays, 7);
    expect(detail.daily.length, 2);
    expect(detail.daily.first.date, '2026-12-01');
    expect(detail.daily.first.plays, 3);
    expect(detail.topTracks.single.trackId, 't1');
    expect(detail.topTracks.single.seconds, 540);
  });

  test('a body that is not a map means "nothing from the account"', () {
    expect(parseStatsDetail(null), isNull);
    expect(parseStatsDetail('nope'), isNull);
    expect(parseStatsDetail([1, 2]), isNull);
  });

  test('missing numbers become zero and missing lists become empty', () {
    final detail = parseStatsDetail(<String, dynamic>{})!;
    expect(detail.totalPlays, 0);
    expect(detail.totalSeconds, 0);
    expect(detail.distinctTracks, 0);
    expect(detail.activeDays, 0);
    expect(detail.daily, isEmpty);
    expect(detail.topTracks, isEmpty);
  });

  test('negative numbers are clamped, never shown as negative counts', () {
    final detail = parseStatsDetail({
      'totalPlays': -5,
      'daily': [
        {'date': '2026-12-01', 'plays': -2, 'seconds': -30},
      ],
    })!;
    expect(detail.totalPlays, 0);
    expect(detail.daily.single.plays, 0);
    expect(detail.daily.single.seconds, 0);
  });

  test('rows without their key are skipped, and odd shapes are ignored', () {
    final detail = parseStatsDetail({
      'daily': [
        {'plays': 1},
        {'date': '', 'plays': 2},
        'nonsense',
        {'date': '2026-12-03', 'plays': 4},
      ],
      'topTracks': [
        {'plays': 1},
        {'trackId': 't9'},
        null,
      ],
    })!;
    expect(detail.daily.single.date, '2026-12-03');
    expect(detail.topTracks.single.trackId, 't9');
  });

  test('stringified numbers are accepted rather than dropped', () {
    final detail = parseStatsDetail({
      'totalPlays': '42',
      'totalSeconds': '90.5',
    })!;
    expect(detail.totalPlays, 42);
    // "90.5" is not an int; it falls back to 0 rather than throwing.
    expect(detail.totalSeconds, 0);
  });
}
