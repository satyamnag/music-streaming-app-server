// My Bhakti must show the ACCOUNT's listening data, not only the device's
// (owner report, 2026-12-12).
//
// Every number on that screen was read from the local `history_table`, so clearing the
// app's cache zeroed the whole journey - for every listener at once - while Supabase
// still held every play in `track_plays` and `/api/me/stats/detail` had been returning
// the same figures since round 5. The screen simply never read them.
//
// The fix keeps ONE calculation (`computeListeningActivity`) and adds a second SOURCE:
// the account's daily rows are mapped into the same per-day shape the local query
// produces. These tests pin the mapping and the preference order.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/provider/history/listening_activity.dart';
import 'package:sangeet/provider/history/top.dart';
import 'package:sangeet/services/sync/user_data_api.dart';

void main() {
  playDurationTests();

  authDependencyTests();

  consentRestoreTests();

  final source = File(
    'lib/provider/history/listening_activity.dart',
  ).readAsStringSync();

  group('the account rows become the same per-day map as the device rows', () {
    test('plays and minutes are summed per day', () {
      final perDay = perDayFromAccountDaily([
        (date: '2026-12-10', plays: 2, seconds: 180),
        (date: '2026-12-10', plays: 1, seconds: 60),
        (date: '2026-12-11', plays: 4, seconds: 600),
      ]);

      final d10 = DateTime(2026, 12, 10);
      final d11 = DateTime(2026, 12, 11);
      expect(perDay[d10]?.plays, 3);
      expect(perDay[d10]?.minutes, 4); // 240 s
      expect(perDay[d11]?.plays, 4);
      expect(perDay[d11]?.minutes, 10); // 600 s
    });

    test('a malformed date is skipped rather than throwing', () {
      final perDay = perDayFromAccountDaily([
        (date: 'not-a-date', plays: 9, seconds: 900),
        (date: '2026-12-10', plays: 1, seconds: 60),
      ]);
      expect(perDay.length, 1);
      expect(perDay[DateTime(2026, 12, 10)]?.plays, 1);
    });

    test('negative values cannot corrupt the totals', () {
      final perDay = perDayFromAccountDaily([
        (date: '2026-12-10', plays: -5, seconds: -600),
      ]);
      expect(perDay[DateTime(2026, 12, 10)]?.plays, 0);
      expect(perDay[DateTime(2026, 12, 10)]?.minutes, 0);
    });

    test('the account map drives the SAME calculation as the local map', () {
      // The point of the mapping: both sources end up in computeListeningActivity,
      // so a play and a minute mean one thing on this screen.
      final now = DateTime(2026, 12, 12, 10);
      final perDay = perDayFromAccountDaily([
        // Three CONSECUTIVE days ending on 'now' below, so the streak is a real one.
        (date: '2026-12-10', plays: 3, seconds: 540),
        (date: '2026-12-11', plays: 2, seconds: 300),
        (date: '2026-12-12', plays: 5, seconds: 900),
      ]);

      final activity = computeListeningActivity(
        perDay: perDay,
        now: now,
        range: HistoryDuration.days30,
      );

      expect(activity.plays, 10);
      expect(activity.totalMinutes, 29); // 1740 s
      expect(activity.devotionalDays, 3);
      expect(activity.currentStreakDays, 3,
          reason: 'three consecutive days ending today');
    });
  });

  group('the account is preferred, the device is the fallback', () {
    test('the provider reads the account first', () {
      expect(source.contains('accountListeningDetailProvider'), isTrue);
      final accountAt = source.indexOf('accountListeningDetailProvider');
      final localAt = source.indexOf('database.customSelect', accountAt);
      expect(accountAt, greaterThan(0));
      expect(localAt, greaterThan(accountAt),
          reason: 'the account branch must come before the local query');
    });

    test('an account with no daily rows falls through to the device', () {
      expect(source.contains('account.daily.isNotEmpty'), isTrue);
    });

    test('a failed account read does not blank the screen', () {
      // The account branch is wrapped, so an offline or consent-off device still shows
      // its own history instead of zeros.
      final accountAt = source.indexOf('accountListeningDetailProvider');
      final region = source.substring((accountAt - 200).clamp(0, accountAt), accountAt + 200);
      expect(region.contains('try {'), isTrue);
      expect(source.contains('} catch (_) {'), isTrue);
    });
  });
}

// The second half of the cache-clear bug (found on the device, 2026-12-12): the local
// consent flag is wiped with the data, so the account read was skipped as "no consent"
// and the screen still showed zeros. The account's own decision is now restored.
void consentRestoreTests() {
  final sync = File('lib/services/sync/user_data_sync.dart').readAsStringSync();
  final stats = File('lib/provider/history/synced_stats.dart').readAsStringSync();
  final api = File('lib/services/sync/user_data_api.dart').readAsStringSync();

  test('the account consent endpoint is actually called now', () {
    // It existed in the client from the start and nothing ever called it.
    expect(api.contains("'/api/me/consent'"), isTrue);
    expect(sync.contains('restoreConsentIfUnknown'), isTrue);
    expect(sync.contains('client.consentState()'), isTrue);
  });

  test('it can only turn consent ON', () {
    // A local OFF must never be overridden by an older decision elsewhere, so the
    // only write in the restore path is start(consent: true).
    final body = sync.substring(
      sync.indexOf('Future<void> restoreConsentIfUnknown'),
      sync.indexOf('/// Mirrors one like/unlike'),
    );
    expect(body.contains('start(consent: true)'), isTrue);
    expect(body.contains('setConsent(false)'), isFalse);
    expect(body.contains('start(consent: false)'), isFalse);
  });

  test('both account readers restore consent before the consent gate', () {
    final occurrences = RegExp(r'restoreConsentIfUnknown\(\)')
        .allMatches(stats)
        .length;
    expect(occurrences, greaterThanOrEqualTo(2));
    // Each must come BEFORE its `if (!hasConsent) return null;`, or the gate still
    // short-circuits on a fresh install.
    for (final gate in RegExp(r'if \(!UserDataSync\.instance\.hasConsent\) return null;')
        .allMatches(stats)) {
      final before = stats.substring((gate.start - 400).clamp(0, gate.start), gate.start);
      expect(before.contains('restoreConsentIfUnknown'),
          isTrue,
          reason: 'the restore must precede the consent gate');
    }
  });
}

// After a wipe the listener must sign in again, and these providers had already
// answered "null" while signed out. Riverpod caches that answer, so without a
// dependency on the auth state the screen would keep showing zeros until a restart.
void authDependencyTests() {
  final stats = File('lib/provider/history/synced_stats.dart').readAsStringSync();

  test('both account readers re-run when the sign-in state changes', () {
    final watches = RegExp(r'ref\.watch\(clerkAuthProvider\);').allMatches(stats).length;
    expect(watches, greaterThanOrEqualTo(2),
        reason: 'each account provider needs the auth dependency');
    expect(stats.contains("import 'package:sangeet/provider/auth/clerk_auth_provider.dart';"),
        isTrue);
  });

  test('the auth dependency is declared before the consent gate', () {
    for (final gate in RegExp(r'if \(!UserDataSync\.instance\.hasConsent\) return null;')
        .allMatches(stats)) {
      final before = stats.substring((gate.start - 600).clamp(0, gate.start), gate.start);
      expect(before.contains('ref.watch(clerkAuthProvider)'), isTrue);
    }
  });
}

// The third piece of the cache-clear investigation (found on the device, 2026-12-12):
// the account had 20 plays but ZERO total seconds, because the app uploaded plays
// without their duration. My Bhakti reads the account now, so Listening Time was 0.0 h
// while "Songs Played" was 20.
void playDurationTests() {
  final player = File('lib/provider/audio_player/audio_player.dart').readAsStringSync();
  final recorder = File('lib/services/sync/play_recorder.dart').readAsStringSync();

  test('the play is recorded WITH its duration', () {
    expect(player.contains('PlayRecorder.instance.record('), isTrue);
    expect(
      player.contains('seconds: track.durationMs <= 0 ? 0 : track.durationMs / 1000'),
      isTrue,
      reason: 'a play uploaded without seconds leaves the account time at zero',
    );
    // The bare id-only call must be gone.
    expect(player.contains('PlayRecorder.instance.record(track.id);'), isFalse);
  });

  test('the recorder still accepts the duration', () {
    expect(recorder.contains('void record(String trackId, {double seconds = 0'),
        isTrue);
  });
}
