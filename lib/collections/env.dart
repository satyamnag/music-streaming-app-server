import 'package:envied/envied.dart';
import 'package:sangeet/utils/platform.dart';

part 'env.g.dart';

enum ReleaseChannel {
  nightly,
  stable,
}

@Envied(obfuscate: true, requireEnvFile: true, path: ".env")
abstract class Env {
  @EnviedField(varName: 'HIDE_DONATIONS', defaultValue: "0")
  static final int _hideDonations = _Env._hideDonations;

  static bool get hideDonations => _hideDonations == 1;

  @EnviedField(varName: 'ENABLE_UPDATE_CHECK', defaultValue: "1")
  static final String _enableUpdateChecker = _Env._enableUpdateChecker;

  @EnviedField(varName: "RELEASE_CHANNEL", defaultValue: "nightly")
  static final String _releaseChannel = _Env._releaseChannel;

  static ReleaseChannel get releaseChannel => _releaseChannel == "stable"
      ? ReleaseChannel.stable
      : ReleaseChannel.nightly;

  @EnviedField(varName: 'SUPABASE_URL')
  static final String supabaseUrl = _Env.supabaseUrl;

  @EnviedField(varName: 'SUPABASE_ANON_KEY')
  static final String supabaseAnonKey = _Env.supabaseAnonKey;

  /// Cloudflare R2 public CDN base URL for the music bucket. Audio files are
  /// streamed from here (no Supabase egress), e.g. `https://music.domain.com`.
  /// Public by design — objects are served from a public R2 bucket + CDN.
  @EnviedField(varName: 'R2_BASE_URL', defaultValue: "")
  static final String r2BaseUrl = _Env.r2BaseUrl;

  @EnviedField(varName: 'CLERK_PUBLISHABLE_KEY')
  static final String clerkPublishableKey = _Env.clerkPublishableKey;

  /// Base URL of the Node API, e.g. `https://admin.soulfulbhakti.com`.
  ///
  /// Public by design (it is just a hostname). It is the base of TWO features:
  ///   * the Razorpay/web entitlement check —
  ///     `lib/services/entitlement/entitlement_service.dart`, and
  ///   * the consented listening-data API `/api/me/*` —
  ///     `lib/services/sync/user_data_sync.dart` (plays, likes, playlists, the
  ///     My Bhakti account totals).
  ///
  /// Empty by default, and empty means both are SKIPPED: a build that was not
  /// given this value behaves exactly as it did before either existed (Play-only
  /// entitlement, nothing uploaded) instead of failing or phoning nowhere.
  ///
  /// The release workflow now treats it as a REQUIRED key: every feature behind
  /// it fails closed and silently, which is the one failure shape a green build
  /// cannot reveal. No secret may ever be added here: everything in this file
  /// ships inside the APK.
  @EnviedField(varName: 'API_BASE_URL', defaultValue: "")
  static final String apiBaseUrl = _Env.apiBaseUrl;

  /// Superwall publishable API key (paywall/monetization). Public by design.
  @EnviedField(varName: 'SUPERWALL_API_KEY', defaultValue: "")
  static final String superwallApiKey = _Env.superwallApiKey;

  /// OneSignal App ID (push notifications & in-app messages). Public by design.
  @EnviedField(varName: 'ONESIGNAL_APP_ID', defaultValue: "")
  static final String oneSignalAppId = _Env.oneSignalAppId;

  /// PostHog project token (`phc_...`). Public by design: it is a client-side
  /// ingest token, the same one that ships inside every copy of the app.
  ///
  /// Empty by default, mirroring [oneSignalAppId]: with no token the SDK is
  /// never set up, so analytics is silently OFF rather than misconfigured.
  /// The service also refuses to collect until the user has opted in - see
  /// lib/services/analytics/posthog_service.dart.
  @EnviedField(varName: 'POSTHOG_API_KEY', defaultValue: "")
  static final String posthogApiKey = _Env.posthogApiKey;

  /// PostHog ingest host for the project's region: `https://us.i.posthog.com`
  /// or `https://eu.i.posthog.com`. Public by design (same as the token).
  ///
  /// Defaults to the US host, which is also the SDK's own default. A blank
  /// value falls back to that default host inside [PostHogConfig.host].
  @EnviedField(
    varName: 'POSTHOG_HOST',
    defaultValue: "https://us.i.posthog.com",
  )
  static final String posthogHost = _Env.posthogHost;

  static bool get enableUpdateChecker =>
      kIsFlatpak || _enableUpdateChecker == "1";

  static String discordAppId = "1176718791388975124";
}
