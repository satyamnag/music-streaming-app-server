import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:sangeet/collections/env.dart';
import 'package:sangeet/services/clerk/clerk_session_token.dart';

/// Upper bound on the ids this client will accept from the server.
///
/// The server caps its own response; this is the client's own guard so a
/// malformed or runaway payload cannot make the app build an enormous list.
const int maxRecentPlays = 50;

/// Parses the `/api/me/recent-plays` body into track ids, preserving the
/// server's order (most recently played first).
///
/// Pure on purpose: the response shape is unit-tested without a server, and a
/// malformed body simply yields an empty list rather than throwing - this feeds a
/// home shelf, and a parse error must never break the screen.
List<String> parseRecentTrackIds(String raw) {
  if (raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const [];
    final ids = decoded['trackIds'];
    if (ids is! List) return const [];

    final out = <String>[];
    final seen = <String>{};
    for (final value in ids) {
      final id = value?.toString().trim() ?? '';
      if (id.isEmpty || seen.contains(id)) continue;
      seen.add(id);
      out.add(id);
      if (out.length >= maxRecentPlays) break;
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// Reads the account's recently played tracks.
///
/// ## Why this exists
/// The app already WRITES plays (`POST /api/me/plays`) and shows them from its
/// own local database, but there was no READ endpoint - so a fresh install, a
/// reinstall, or a second device showed no Recently Played at all, while the web
/// app showed the same account's real history. This is the client half of the
/// `GET /api/me/recent-plays` endpoint added alongside it (owner's round-5 items
/// 11 and 12).
///
/// ## Safety
///  * Nothing here throws: a failure returns an empty list and the caller keeps
///    whatever it already had (the local history is still the primary source).
///  * Returns early when the build has no API base or the listener is signed out,
///    which is what an offline launch and a signed-out session look like.
///  * The transport is injectable so the request shape is unit-tested.
class RecentPlaysSync {
  RecentPlaysSync._();
  static final RecentPlaysSync instance = RecentPlaysSync._();

  /// Test seam: overrides the HTTP transport. Production leaves this null.
  @visibleForTesting
  static Future<({int status, String body})> Function(
    String method,
    String path,
    String? token,
    Map<String, dynamic>? body,
  )? transportOverride;

  bool get isConfigured => Env.apiBaseUrl.trim().isNotEmpty;

  /// The account's recent track ids, most recent first. Empty when signed out,
  /// offline, not configured, or when the account has no stored plays.
  Future<List<String>> fetch({int limit = 20}) async {
    final path = '/api/me/recent-plays?limit=${limit.clamp(1, maxRecentPlays)}';
    final result = await _send('GET', path, null);
    if (result == null || result.status < 200 || result.status >= 300) {
      return const [];
    }
    return parseRecentTrackIds(result.body);
  }

  Future<({int status, String body})?> _send(
    String method,
    String path,
    Map<String, dynamic>? body,
  ) async {
    // The test seam replaces the WHOLE transport, so it is checked before the API
    // base and the Clerk bridge: neither exists under `flutter_test`.
    final override = transportOverride;
    if (override != null) return override(method, path, 'test-token', body);

    final base = Env.apiBaseUrl.trim();
    if (base.isEmpty) return null;
    try {
      final token = await clerkSessionToken();
      if (token == null || token.isEmpty) return null;

      final uri = Uri.parse('$base$path');
      final headers = <String, String>{
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
      };
      final response =
          await http.get(uri, headers: headers).timeout(const Duration(seconds: 10));
      return (status: response.statusCode, body: response.body);
    } catch (error) {
      debugPrint('[recent-plays] fetch skipped: $error');
      return null;
    }
  }
}
