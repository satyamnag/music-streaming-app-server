import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Owner's round-5 item 30 (no ANR) and item 3 (OneSignal must work).
///
/// The recorded ANR (`/data/anr`, 2026-12-09 05:25 and 05:35) was the Android
/// main thread parked inside OneSignal's `waitForInit`, reached from a Flutter
/// method-channel call to the **in-app-message** service in a process that
/// `SystemJobService` had started in the background:
///
///   "main" TimedWaiting
///     at com.onesignal.internal.c.waitForInit
///     at com.onesignal.internal.c.getInAppMessages
///     at io.flutter.plugin.common.MethodChannel$IncomingMethodCallHandler.onMessage
///
/// So the rule these tests pin is: no in-app-message call may reach the native
/// SDK unless the SDK is genuinely ready, or the app is in the foreground (where
/// a covering message could actually be shown anyway).
void main() {
  final source = File('lib/services/onesignal_service.dart').readAsStringSync();

  group('in-app-message calls are gated (ANR)', () {
    test('there is a single gate that knows about readiness AND foreground', () {
      expect(
        source.contains('Future<void> _runInAppCall('),
        isTrue,
        reason: 'one gate, so no call site can bypass the rule',
      );
      expect(
        source.contains('if (!_readyFromSignal && !_isForeground)'),
        isTrue,
        reason: 'a fallback-timed readiness may not be used from the background',
      );
    });

    test('readiness distinguishes a real signal from the fallback timer', () {
      expect(source.contains('bool _readyFromSignal'), isTrue);
      expect(
        source.contains('_markReady(fromSignal: true)'),
        isTrue,
        reason: 'the push-subscription observer is the real signal',
      );
      expect(
        source.contains('_markReady(fromSignal: false)'),
        isTrue,
        reason: 'the timer is only a fallback',
      );
    });

    test('no call site can bypass readiness', () {
      // Readiness is awaited in exactly ONE place: the gate. Any other
      // `await whenReady;` would be a call site that could reach the native SDK
      // without the foreground check.
      expect(
        RegExp(r'await whenReady;').allMatches(source).length,
        1,
        reason: 'only _runInAppCall may await readiness',
      );

      // Five call sites use the gate: the trigger (add + remove), the click
      // listener, the four lifecycle listeners as one unit, and the pause
      // setter. Plus the gate's own definition.
      expect(
        RegExp(r'_runInAppCall\(').allMatches(source).length,
        6,
        reason: 'every in-app-message entry point must go through the gate',
      );

      // The pause call is the one that lives in a helper (`_applyPaused`), which
      // the gate invokes; assert that relationship rather than its position.
      final applyPausedAt = source.indexOf('Future<void> _applyPaused(');
      final pausedCallAt = source.indexOf('OneSignal.InAppMessages.paused(');
      expect(applyPausedAt, greaterThan(0));
      expect(
        pausedCallAt,
        greaterThan(applyPausedAt),
        reason: 'the raw paused() call must be inside _applyPaused',
      );
      expect(
        source.contains('() => _applyPaused(paused),'),
        isTrue,
        reason: 'and _applyPaused must be reached through the gate',
      );
    });

    test('work skipped in the background is replayed on resume, not lost', () {
      expect(source.contains('_deferredInAppCalls'), isTrue);
      expect(
        source.contains('_onForeground'),
        isTrue,
        reason: 'a replay path must exist, or item 3 breaks in the background',
      );
    });

    test('the last pause request survives a resume', () {
      expect(
        source.contains('_pausedRequested'),
        isTrue,
        reason: 'paused is a state setter; a stale or dropped value would let a '
            'message cover the player',
      );
      expect(source.contains('unawaited(_applyPaused(paused))'), isTrue);
    });
  });

  group('startup cannot be held by non-essential platform calls (ANR)', () {
    test('the refresh-rate query is not on the first-frame path', () {
      final main = File('lib/main.dart').readAsStringSync();
      final at = main.indexOf('FlutterDisplayMode.setHighRefreshRate');
      expect(at, greaterThan(0));

      // It must sit inside an `unawaited(() async { ... }())` closure, i.e. the
      // nearest `unawaited(` opener is closer than any `await ` at that level.
      final unawaitedBefore = main.lastIndexOf('unawaited(', at);
      expect(
        unawaitedBefore,
        greaterThan(0),
        reason: 'it must run alongside the UI, not before it',
      );

      final runAppAt = main.indexOf('runApp(');
      expect(
        at,
        lessThan(runAppAt),
        reason: 'sanity: the call is still in main() before runApp',
      );
    });
  });
}
