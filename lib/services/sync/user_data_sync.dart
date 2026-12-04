/// Uploads queued listening data: consent first, then the play batch.
///
/// ORDER MATTERS
///   The server answers 403 until consent has been recorded, so this always sets
///   consent before it sends anything. Consent mirrors the app's existing gate: the
///   caller passes the decision it already made, this class never invents one.
///
/// SAFETY
///   * Every failure is swallowed. A sync problem must never reach playback, the
///     UI or the crash reporter.
///   * It does nothing at all when the API base or the Clerk session is missing,
///     which is what an offline launch or a signed-out listener looks like.
///   * One flush at a time: [flushNow] returns early while a run is in progress,
///     so a periodic timer and an event-triggered call cannot overlap and double
///     the traffic.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:sangeet/collections/env.dart';
import 'package:sangeet/services/clerk/clerk_session_token.dart';

import 'play_recorder.dart';
import 'user_data_api.dart';

class UserDataSync {
  UserDataSync._();

  static final UserDataSync instance = UserDataSync._();

  Timer? _timer;
  bool _running = false;

  /// The listener's consent decision, as the app's gate decided it.
  bool _consent = false;

  /// Starts the periodic flush. Idempotent: calling twice keeps one timer.
  void start({required bool consent, Duration every = const Duration(minutes: 2)}) {
    _consent = consent;
    _timer?.cancel();
    if (!consent) return;
    _timer = Timer.periodic(every, (_) => unawaited(flushNow()));
    unawaited(flushNow());
  }

  /// Updates the decision when the listener changes it.
  void setConsent(bool consent) {
    _consent = consent;
    if (!consent) {
      _timer?.cancel();
      _timer = null;
      unawaited(PlayRecorder.instance.discard());
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Consent + one batch. Never throws.
  Future<void> flushNow() async {
    if (_running || !_consent) return;
    final base = Env.apiBaseUrl.trim();
    if (base.isEmpty) return;

    _running = true;
    try {
      final token = await clerkSessionToken();
      if (token == null || token.isEmpty) return;

      final api = UserDataApi((method, path, body) => _send(base, token, method, path, body));
      final accepted = await api.setConsent(true);
      if (!accepted) return;
      await PlayRecorder.instance.flush(api);
    } catch (error) {
      debugPrint('[sync] flush skipped: $error');
    } finally {
      _running = false;
    }
  }

  Future<SyncResponse> _send(
    String base,
    String token,
    String method,
    String path,
    Map<String, dynamic>? body,
  ) async {
    final uri = Uri.parse(base.replaceAll(RegExp(r'/+$'), '') + path);
    final headers = {
      'authorization': 'Bearer $token',
      'content-type': 'application/json',
      'accept': 'application/json',
    };
    late http.Response response;
    switch (method) {
      case 'POST':
        response = await http.post(uri, headers: headers, body: jsonEncode(body ?? {}));
        break;
      case 'PUT':
        response = await http.put(uri, headers: headers, body: jsonEncode(body ?? {}));
        break;
      default:
        response = await http.get(uri, headers: headers);
    }
    return SyncResponse(response.statusCode, decodeBody(response.body));
  }
}
