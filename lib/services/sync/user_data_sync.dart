/// Uploads queued listening data (and writes likes / playlists / reads the
/// account's own aggregates) through the consented `/api/me/*` API.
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
///   * The write-through helpers ([setLike], [syncPlaylists]) are BEST EFFORT:
///     the local store stays the source of truth for the UI (the app must keep
///     working signed out and offline), and the server copy is what makes those
///     facts available on another device and in the admin's aggregates.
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

  /// Whether the listener's data may be uploaded at all.
  bool get hasConsent => _consent;

  /// True when this build carries an API base. A build without one keeps the
  /// whole feature inert, which is what every build did before the owner
  /// configured `API_BASE_URL`.
  bool get isConfigured => Env.apiBaseUrl.trim().isNotEmpty;

  /// Starts the periodic flush. Idempotent: calling twice keeps one timer.
  void start(
      {required bool consent, Duration every = const Duration(minutes: 2)}) {
    _consent = consent;
    _timer?.cancel();
    _timer = null;
    if (!consent) return;
    // Without an API base there is nothing to flush to: leaving the timer off
    // keeps an unconfigured build exactly as idle as it was before.
    if (!isConfigured) return;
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

  /// Applies a consent decision made in Settings (the analytics switch), where
  /// the answer can arrive long after startup.
  ///
  /// Turning consent ON starts the periodic upload; turning it OFF stops it and
  /// drops the queued plays, exactly like [setConsent(false)].
  void applyConsent(bool consent) {
    if (consent) {
      start(consent: true);
    } else {
      setConsent(false);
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
      final api = await this.api();
      if (api == null) return;
      final accepted = await api.setConsent(true);
      if (!accepted) return;
      await PlayRecorder.instance.flush(api);
    } catch (error) {
      debugPrint('[sync] flush skipped: $error');
    } finally {
      _running = false;
    }
  }

  /// A client bound to the current API base and Clerk session token, or null
  /// when the build has no base or the listener is signed out.
  Future<UserDataApi?> api() async {
    final base = Env.apiBaseUrl.trim();
    if (base.isEmpty) return null;
    try {
      final token = await clerkSessionToken();
      if (token == null || token.isEmpty) return null;
      return UserDataApi(
        (method, path, body) => _send(base, token, method, path, body),
      );
    } catch (error) {
      debugPrint('[sync] no client: $error');
      return null;
    }
  }

  /// Restores the ACCOUNT's own analytics consent decision.
  ///
  /// ## Why this is needed (owner report, 2026-12-12)
  /// Consent is kept in the local `_consent` flag, set by the Settings switch. Clearing
  /// the app's data - or installing fresh, or opening the app on a second device -
  /// starts that flag at FALSE, so every `/api/me/*` read was skipped as "no consent"
  /// and My Bhakti fell back to the device's empty history, which is why clearing the
  /// cache still showed zeros after the screen had been switched to account data.
  /// The account already knows what the listener decided, and it is the authority, so
  /// it is asked once here.
  ///
  /// ## Safety
  ///  * It only ever turns consent ON. A local OFF stays OFF, so declining in THIS
  ///    install is never overridden by an older decision elsewhere.
  ///  * No API base, signed out, offline or a failed call all simply return, leaving
  ///    the flag exactly as it was.
  ///  * Idempotent and cheap: it returns immediately once consent is on.
  Future<void> restoreConsentIfUnknown() async {
    if (_consent) return;
    if (!isConfigured) return;
    try {
      final client = await api();
      if (client == null) return;
      if (!await client.consentState()) return;
      // `start` sets the flag AND (re)starts the periodic upload, exactly as the
      // Settings switch does when consent is turned on.
      start(consent: true);
      debugPrint('[sync] analytics consent restored from the account');
    } catch (error) {
      debugPrint('[sync] consent not restored: $error');
    }
  }

  /// Reads the optional contact phone for the signed-in account.
  Future<({String countryCode, String phone})?> fetchPhone() async {
    try {
      final client = await api();
      if (client == null) return null;
      return await client.getPhone();
    } catch (error) {
      debugPrint('[sync] phone not read: $error');
      return null;
    }
  }

  /// Stores (or clears) the optional contact phone. Never throws.
  Future<bool> savePhone({
    required String countryCode,
    required String phone,
  }) async {
    try {
      final client = await api();
      if (client == null) return false;
      return await client.setPhone(countryCode: countryCode, phone: phone);
    } catch (error) {
      debugPrint('[sync] phone not saved: $error');
      return false;
    }
  }
  /// Mirrors one like/unlike to the account.
  ///
  /// Consent-gated and best-effort: the local liked-songs table is what the UI
  /// reads, so a failure here costs nothing the listener can see — it only means
  /// another device will not see this like until the next successful write.
  Future<void> setLike(String trackId, bool liked) async {
    if (!_consent || trackId.isEmpty) return;
    try {
      final client = await api();
      if (client == null) return;
      if (!await client.setConsent(true)) return;
      await client.setLike(trackId, liked);
    } catch (error) {
      debugPrint('[sync] like not uploaded: $error');
    }
  }

  /// The account's liked track ids, most recently liked first.
  ///
  /// The READ half of item 18. Returns an empty list when consent is off, when the
  /// account cannot be reached, or when nothing was ever liked - so the caller can
  /// treat "empty" as "nothing to restore" without having to distinguish the cases.
  Future<List<String>> fetchLikes() async {
    if (!_consent) return const [];
    try {
      final client = await api();
      if (client == null) return const [];
      if (!await client.setConsent(true)) return const [];
      return await client.fetchLikes();
    } catch (error) {
      debugPrint('[sync] likes not readable: $error');
      return const [];
    }
  }

  /// The account's listening detail for the My Bhakti screen, or null when it cannot
  /// be read (consent off, signed out, offline).
  ///
  /// Consent-gated for the same reason as every other read of listening data: with
  /// analytics off nothing was ever stored, so there is nothing to return.
  Future<AccountListeningDetail?> fetchStatsDetail() async {
    if (!_consent) return null;
    try {
      final client = await api();
      if (client == null) return null;
      if (!await client.setConsent(true)) return null;
      return await client.myStatsDetail();
    } catch (error) {
      debugPrint('[sync] stats detail not readable: $error');
      return null;
    }
  }

  /// Uploads a batch of likes so the account catches up with likes made while the
  /// listener had analytics OFF.
  ///
  /// Consent-gated like every other write here: this is called only after consent is
  /// turned ON, and it does nothing at all if consent is off. One request for the
  /// whole set, never a round trip per like, and it only ever ADDS likes - a
  /// back-fill must not be able to delete anything on the account.
  Future<void> setLikesBulk(List<String> trackIds) async {
    if (!_consent || trackIds.isEmpty) return;
    try {
      final client = await api();
      if (client == null) return;
      if (!await client.setConsent(true)) return;
      await client.setLikesBulk(trackIds);
    } catch (error) {
      debugPrint('[sync] likes not uploaded: $error');
    }
  }

  /// Uploads the device's playlist set (a full replace on the server).
  ///
  /// [playlists] is the document the local server's
  /// `/supabase/user-playlists/export` route returns. The server replaces the
  /// whole set in one transaction, which is why the caller sends all of them and
  /// never a delta.
  Future<void> syncPlaylists(List<Map<String, dynamic>> playlists) async {
    if (!_consent) return;
    try {
      final client = await api();
      if (client == null) return;
      if (!await client.setConsent(true)) return;
      await client.replacePlaylists(playlists);
    } catch (error) {
      debugPrint('[sync] playlists not uploaded: $error');
    }
  }

  /// Global play counts for [trackIds], or an empty map.
  Future<Map<String, int>> playCounts(List<String> trackIds) async {
    if (!_consent || trackIds.isEmpty) return const {};
    try {
      final client = await api();
      if (client == null) return const {};
      return await client.playCounts(trackIds);
    } catch (error) {
      debugPrint('[sync] play counts unavailable: $error');
      return const {};
    }
  }

  /// This account's own listening totals, or null when unavailable.
  ///
  /// Deliberately NOT gated on [_consent] here: the caller only asks when it
  /// already knows the listener consented (the My Bhakti screen reads the same
  /// switch), and the server enforces the gate itself with a 403.
  Future<Map<String, dynamic>?> myStats() async {
    try {
      final client = await api();
      if (client == null) return null;
      return await client.myStats();
    } catch (error) {
      debugPrint('[sync] stats unavailable: $error');
      return null;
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
        response = await http.post(uri,
            headers: headers, body: jsonEncode(body ?? {}));
        break;
      case 'PUT':
        response =
            await http.put(uri, headers: headers, body: jsonEncode(body ?? {}));
        break;
      default:
        response = await http.get(uri, headers: headers);
    }
    return SyncResponse(response.statusCode, decodeBody(response.body));
  }
}
