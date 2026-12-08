import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:sangeet/collections/env.dart';
import 'package:sangeet/services/clerk/clerk_session_token.dart';

/// Normalizes a content-language value for storage.
///
/// `null`/blank means "All languages". Anything longer than [maxLanguageLength]
/// is refused (returns null) rather than truncated, because a truncated
/// language name would silently filter the catalogue to nothing.
///
/// Pure, so the rule is unit-tested without a network or a widget.
const int maxLanguageLength = 40;

String? normalizeContentLanguage(String? value) {
  final raw = (value ?? '').trim();
  if (raw.isEmpty) return null;
  if (raw.length > maxLanguageLength) return null;
  // A catalogue language is a name. Anything with a control character is not,
  // and would only make an unreadable option in the picker.
  for (final unit in raw.codeUnits) {
    if (unit < 0x20 || unit == 0x7F) return null;
  }
  return raw;
}

/// Persists the listener's CONTENT language to their account.
///
/// ## Why this is not the analytics preferences blob
/// The existing `/api/me/preferences` endpoint stores opaque app state but is
/// gated on the listener's **analytics** consent (`requireConsent`). A language
/// preference is app functionality, not analytics: a listener who declined
/// analytics must still be able to keep their chosen language on their account.
/// It therefore has its own tiny endpoint and its own column
/// (`user_profiles.content_language`), which is a plain preference like the
/// account's name.
///
/// ## Safety
///  * Nothing here throws. A sync failure must never reach the UI; the local
///    value (SharedPreferences) stays the source of truth for the running app.
///  * Every call returns early when the build has no API base or the listener is
///    signed out, which is what an offline launch or a signed-out session looks
///    like.
///  * The transport is injectable so the request/response shape is unit-tested
///    without a server.
class ContentLanguageSync {
  ContentLanguageSync._();
  static final ContentLanguageSync instance = ContentLanguageSync._();

  /// Test seam: overrides the HTTP transport. Production leaves this null.
  @visibleForTesting
  static Future<({int status, String body})> Function(
    String method,
    String path,
    String? token,
    Map<String, dynamic>? body,
  )? transportOverride;

  bool get isConfigured => Env.apiBaseUrl.trim().isNotEmpty;

  /// The language stored on the account, or null when there is none / the
  /// account cannot be reached.
  Future<String?> fetch() async {
    final result = await _send('GET', '/api/me/content-language', null);
    if (result == null || result.status < 200 || result.status >= 300) {
      return null;
    }
    final value = _fieldFrom(result.body);
    return normalizeContentLanguage(value);
  }

  /// Stores [language] on the account. Returns true when the server confirmed.
  ///
  /// A null/blank [language] means "All languages" and is stored as SQL NULL.
  Future<bool> save(String? language) async {
    final value = normalizeContentLanguage(language);
    final result = await _send(
      'PUT',
      '/api/me/content-language',
      {'contentLanguage': value},
    );
    return result != null && result.status >= 200 && result.status < 300;
  }

  String? _fieldFrom(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? decoded['contentLanguage']?.toString() : null;
    } catch (_) {
      return null;
    }
  }

  Future<({int status, String body})?> _send(
    String method,
    String path,
    Map<String, dynamic>? body,
  ) async {
    // The test seam replaces the WHOLE transport, so it is checked before the
    // API base and the Clerk bridge: neither exists under `flutter_test`, and a
    // test must be able to assert the request shape without them.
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
        if (body != null) 'Content-Type': 'application/json',
      };
      final response = await (method == 'GET'
              ? http.get(uri, headers: headers)
              : http.put(
                  uri,
                  headers: headers,
                  body: jsonEncode(body ?? const <String, dynamic>{}),
                ))
          .timeout(const Duration(seconds: 10));
      return (status: response.statusCode, body: response.body);
    } catch (error) {
      debugPrint('[content-language] sync skipped: $error');
      return null;
    }
  }
}
