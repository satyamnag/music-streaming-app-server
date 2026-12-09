import 'dart:async';
import 'dart:ui';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' as material;
import 'package:flutter/services.dart';
import 'package:flutter_discord_rpc/flutter_discord_rpc.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:home_widget/home_widget.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:local_notifier/local_notifier.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:metadata_god/metadata_god.dart';
import 'package:sangeet/services/analytics/firebase_analytics_service.dart';
import 'package:sangeet/services/analytics/posthog_service.dart';
import 'package:onesignal_flutter/onesignal_flutter.dart';
import 'package:sangeet/modules/notifications/app_notification.dart';
import 'package:sangeet/modules/notifications/notifications_store.dart';
import 'package:sangeet/services/app_deep_link_router.dart';
import 'package:sangeet/services/downloads/downloads_store.dart';
import 'package:sangeet/services/sync/play_recorder.dart';
import 'package:sangeet/services/sync/user_data_sync.dart';
import 'package:sangeet/services/onesignal_service.dart';
import 'package:sangeet/services/superwall_service.dart';
import 'package:sangeet/services/clerk/clerk_session_token.dart';
import 'package:sangeet/services/entitlement/entitlement_service.dart';
import 'package:sangeet/modules/monetization/premium_access.dart';
import 'package:sangeet/services/install_referrer/referrer_service.dart';
import 'package:smtc_windows/smtc_windows.dart';

import 'package:sangeet/collections/env.dart';
import 'package:sangeet/collections/http-override.dart';
import 'package:sangeet/collections/intents.dart';
import 'package:sangeet/collections/routes.dart';
import 'package:sangeet/hooks/configurators/use_close_behavior.dart';

import 'package:sangeet/hooks/configurators/use_fix_window_stretching.dart';
import 'package:sangeet/hooks/configurators/use_get_storage_perms.dart';
import 'package:sangeet/hooks/configurators/use_has_touch.dart';
import 'package:sangeet/models/database/database.dart';
import 'package:sangeet/modules/settings/color_scheme_picker_dialog.dart';
import 'package:sangeet/modules/settings/bhakti_color_scheme.dart';
import 'package:sangeet/modules/splash/splash_gate.dart';
import 'package:sangeet/modules/splash/splash_screen.dart';
import 'package:sangeet/provider/audio_player/audio_player_streams.dart';
import 'package:sangeet/provider/database/database.dart';
import 'package:sangeet/provider/glance/glance.dart';
import 'package:sangeet/provider/metadata_plugin/metadata_plugin_provider.dart';
import 'package:sangeet/provider/metadata_plugin/updater/update_checker.dart';
import 'package:sangeet/provider/server/bonsoir.dart';
import 'package:sangeet/provider/server/server.dart';
import 'package:sangeet/provider/tray_manager/tray_manager.dart';
import 'package:sangeet/l10n/l10n.dart';
import 'package:sangeet/l10n/app_localizations_fallback_delegate.dart';
import 'package:sangeet/provider/connect/clients.dart';
import 'package:sangeet/provider/user_preferences/user_preferences_provider.dart';
import 'package:sangeet/services/audio_player/audio_player.dart';
import 'package:sangeet/services/cli/cli.dart';
import 'package:sangeet/services/image_cache/app_image_cache_manager.dart';
import 'package:sangeet/services/image_cache/image_cache_diagnostics.dart';
import 'package:sangeet/services/kv_store/encrypted_kv_store.dart';
import 'package:sangeet/services/kv_store/kv_store.dart';
import 'package:sangeet/services/logger/logger.dart';
import 'package:sangeet/services/wm_tools/wm_tools.dart';
import 'package:sangeet/utils/migrations/sandbox.dart';
import 'package:sangeet/utils/platform.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:window_manager/window_manager.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:yt_dlp_dart/yt_dlp_dart.dart';

Future<void> main(List<String> rawArgs) async {
  if (rawArgs.contains("web_view_title_bar")) {
    WidgetsFlutterBinding.ensureInitialized();
    if (runWebViewTitleBarWidget(rawArgs)) {
      return;
    }
  }
  final arguments = await startCLI(rawArgs);
  AppLogger.initialize(arguments["verbose"]);

  AppLogger.runZoned(() async {
    WidgetsFlutterBinding.ensureInitialized();

    HttpOverrides.global = BadCertificateAllowlistOverrides();

    // await registerWindowsScheme("spotify");

    tz.initializeTimeZones();

    // Firebase Crashlytics. Initialize once at startup and wire the Crashlytics
    // error handlers so all uncaught Flutter fatal errors and uncaught async
    // errors are recorded.
    //
    // Crashlytics only: Firebase Analytics was initialised here and collected
    // unconditionally, with no consent decision and no way for the user to say
    // no. Product analytics now lives in PostHog and starts only after an
    // explicit opt-in (see the PostHogService.initialize call below).
    //
    // NOT AWAITED (2026-12-07 cold-start work): Firebase init is a
    // platform-channel call that takes hundreds of milliseconds - and on a device
    // with a slow Play Services handshake, seconds. While it was awaited, the
    // NATIVE LAUNCH SCREEN stayed on screen for that whole time, which is the
    // "icon sits there forever" the owner recorded. Nothing on the first frame
    // needs Firebase, so it now runs alongside the UI.
    //
    // The error handlers are installed IMMEDIATELY (they only need AppLogger, so
    // framework errors are still logged to the file on the very first frame) and
    // the Crashlytics forwarder attaches itself once Firebase is ready. Forwarding
    // is gated by `crashlyticsReady` because calling into Crashlytics before
    // Firebase is initialized throws "Firebase has not been initialized".
    var crashlyticsReady = false;
    FlutterError.onError = (errorDetails) {
      // CHAIN, never replace: AppLogger's handler (installed in
      // AppLogger.runZoned) writes framework errors to the local log file.
      // Replacing it with Crashlytics alone silently disabled file logging
      // on the common Android path. Log the FULL details object (not just
      // .exception) so debug logs carry the widget context ("relevant
      // error-causing widget") instead of only the exception text.
      AppLogger.reportError(
        errorDetails,
        errorDetails.stack ?? StackTrace.current,
        "framework: ${errorDetails.library ?? 'Flutter'}",
      );
      if (crashlyticsReady) {
        FirebaseCrashlytics.instance.recordFlutterFatalError(errorDetails);
      }
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      if (crashlyticsReady) {
        FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
      }
      return true;
    };

    // Friendly error widget for uncaught build/layout errors. In release the
    // framework would otherwise show the raw red/black error screen; any
    // framework error is also logged (file + crash reporter) first.
    material.ErrorWidget.builder = (errorDetails) {
      if (kReleaseMode) {
        AppLogger.reportError(errorDetails.exception, errorDetails.stack);
      }
      return const material.Material(
        color: material.Color(0xFF111111),
        child: material.Center(
          child: material.Padding(
            padding: material.EdgeInsets.all(24),
            child: material.Text(
              'Something went wrong. Please restart the app.',
              textAlign: material.TextAlign.center,
              style: material.TextStyle(
                  color: material.Colors.white, fontSize: 15),
            ),
          ),
        ),
      );
    };

    await migrateMacOsFromSandboxToNoSandbox();

    // force High Refresh Rate on some Android devices (like One Plus).
    // Bounded: the display-mode query is a platform channel that can stall on
    // rare devices; a timeout simply leaves the default refresh rate.
    //
    // NOT awaited (2026-12-09, ANR/startup work): this used to sit on the
    // first-frame path with a FIVE-SECOND timeout, so a device that stalled the
    // display-mode channel held the launch screen for that whole time before the
    // app painted anything - indistinguishable from a hang. A refresh-rate
    // preference cannot affect what the first frame draws, so it now runs
    // alongside the UI.
    if (kIsAndroid) {
      unawaited(() async {
        try {
          await FlutterDisplayMode.setHighRefreshRate()
              .timeout(const Duration(seconds: 5));
        } catch (_) {
          // Display-mode query stalled/hung — keep the default refresh rate.
        }
      }());
    }
    if (!kIsWeb) {
      MetadataGod.initialize();
    }

    await KVStoreService.initialize();

    // ANALYTICS + CRASH-TRANSPORT WARM-UP — deliberately NOT on the first-frame
    // path (2026-12-07 cold-start work).
    //
    // These three used to be awaited before runApp(): Firebase.initializeApp
    // (hundreds of ms, seconds on a slow Play-Services handshake), PostHog setup,
    // and the Firebase Analytics consent application. None of them can affect
    // anything the first frame draws - they are telemetry and a crash transport -
    // yet they held the NATIVE LAUNCH SCREEN on screen for their whole duration,
    // which is exactly what the owner recorded as "the icon sits there".
    //
    // The order inside the closure is the order they had before, because it
    // matters: PostHog reads the stored consent decision (so it runs after
    // KVStoreService.initialize above), and the Analytics consent is applied after
    // BOTH Firebase and PostHog because it forwards PostHog's decision.
    unawaited(() async {
      if (kIsAndroid || kIsIOS) {
        try {
          await Firebase.initializeApp().timeout(const Duration(seconds: 10));
          crashlyticsReady = true;
        } catch (_) {
          // Firebase unavailable (misconfigured, crashed, or timed out). The app
          // runs normally; Crashlytics simply stays unattached this session.
        }
      }

      // Product analytics. Two independent gates, both closed by default:
      // POSTHOG_API_KEY must be present in .env, and the user must have opted in
      // via Settings > Privacy. With no consent the SDK is never set up, so no
      // distinct id is created and nothing is queued or sent.
      try {
        await PostHogService.instance.initialize(
          projectToken: Env.posthogApiKey,
          host: Env.posthogHost,
          // Labels PostHog Logs records so a nightly build's logs can be told
          // apart from a stable one's. The version is left to the native default.
          environment: Env.releaseChannel.name,
        );

        // Google Analytics for Firebase obeys the SAME decision, applied right
        // after the stored one is loaded. It starts switched off in the manifest
        // (firebase_analytics_collection_enabled=false), so this is the only place
        // collection can be turned on - and only for a listener who opted in.
        if (crashlyticsReady) {
          await FirebaseAnalyticsService.instance
              .applyConsent(PostHogService.instance.hasConsent);
        }
      } catch (_) {
        // Telemetry must never break the app.
      }

      // Installation-verification harness. A no-op in every shipping build: it
      // needs BOTH the compile-time define POSTHOG_VERIFY_OPTIN (passed only by
      // the verification dispatch) AND a debug build. It grants consent through
      // the same API the Settings toggle uses - see
      // PostHogService.verifyOptInIfRequested for why both gates exist.
      try {
        if (await PostHogService.instance.verifyOptInIfRequested()) {
          // One labelled event so a verification run is identifiable in PostHog
          // next to the lifecycle events the SDK captures when it is set up.
          await PostHogService.instance.capture(
            'analytics_verification_optin',
            properties: {'release_channel': Env.releaseChannel.name},
          );
          // And one log record, so the Logs pipeline is verified by the same run
          // rather than being taken on trust. Constant text, no user data.
          await PostHogService.instance.log(
            'analytics verification run',
            attributes: {'release_channel': Env.releaseChannel.name},
          );
          // Send it now. The SDK otherwise batches (every 30s or 20 events), and a
          // verification build may be stopped before the next automatic flush -
          // which would make a working pipeline look broken.
          await PostHogService.instance.flush();
        }
      } catch (_) {
        // Verification harness only; never fatal.
      }
    }());

    // Install the catalogue-sized image cache before the first frame, so every
    // CachedNetworkImageProvider in the app (UniversalImage and the surfaces
    // that build a provider directly) serves from it instead of
    // flutter_cache_manager's 200-object default. That default evicted artwork
    // still in use and made images refetch on every launch - see
    // lib/services/image_cache/app_image_cache_manager.dart.
    configureImageCache();
    // Marks the start of this launch for the cache diagnostic. A no-op unless
    // the build was compiled with --dart-define=IMAGE_CACHE_DIAGNOSTICS=true;
    // see lib/services/image_cache/image_cache_diagnostics.dart.
    imageCacheDiagnosticsStart();
    // The offline index is loaded before the first frame, because the first audio
    // source built for a downloaded track must resolve to its local file
    // (SangeetMedia.uriFor reads this store synchronously). The store swallows its
    // own failures, so a damaged index can never stop startup.
    await DownloadsStore.instance.initialize();
    // Durable play queue, before any playback can start.
    await PlayRecorder.instance.initialize();

    // Listening-data upload, only for a listener who accepted the consent gate and
    // only when this build has an API base. The service swallows every failure, so
    // a sync problem can never affect startup or playback.
    if (PostHogService.instance.hasConsent &&
        Env.apiBaseUrl.trim().isNotEmpty) {
      UserDataSync.instance.start(consent: true);
    }

    if (kIsDesktop) {
      await windowManager.setPreventClose(true);
      await YtDlp.instance
          .setBinaryLocation(
            KVStoreService.getYoutubeEnginePath(YoutubeClientEngine.ytDlp) ??
                "yt-dlp${kIsWindows ? '.exe' : ''}",
          )
          .catchError((e, stack) => null);
      await FlutterDiscordRPC.initialize(Env.discordAppId);
    }

    if (kIsWindows) {
      await SMTCWindows.initialize();
    }

    // The encrypted KV store's key lives in the platform keystore, and reading it
    // is a platform-channel round trip (tens to hundreds of ms on Android). No
    // code path reads `EncryptedKvStoreService.encryptionKeySync` today - the
    // symbol has no callers under lib/ - so the read moved into the warm-up closure
    // above instead of delaying the first frame. Anything that DOES need it
    // synchronously in future must await its own read first; `encryptionKeySync`
    // asserts loudly (null check) rather than silently returning a wrong key.
    unawaited(() async {
      try {
        await EncryptedKvStoreService.initialize();
      } catch (_) {
        // Keystore unavailable; nothing in the app depends on it yet.
      }
    }());

    final database = AppDatabase();

    if (kIsDesktop) {
      await localNotifier.setup(appName: "Soulful Bhakti Songs");
      await WindowManagerTools.initialize();
    }

    if (kIsIOS) {
      HomeWidget.setAppGroupId("group.sangeet_home_player_widget");
    }

    // Superwall paywall/monetization SDK, via the centralized service wrapper.
    // The public API key is public by design; configure only when present.
    if (Env.superwallApiKey.isNotEmpty) {
      SuperwallService.instance.configure(Env.superwallApiKey);
      // Keep the subscription status cached so non-widget code (stream
      // handlers, prefetchers, TrackTile) can check premium access.
      PremiumAccess.subscribeToStatus();
    }

    // Server-verified entitlement for the Razorpay (web) rail. Configured
    // unconditionally: with no API_BASE_URL the check is a no-op, so a build
    // that has not been given one behaves exactly as it did before.
    //
    // The first real check runs from ClerkAuthNotifier once the session
    // resolves — not here, where no session exists yet.
    EntitlementService.configure(clerkSessionToken);

    // OneSignal push notifications & in-app messages, via the centralized
    // service wrapper. The App ID is public by design; initialize only when a
    // VALID App ID is configured. Push permission is NOT requested here — it
    // is requested from explicit user actions (after sign-in and from the
    // profile popup).
    if (kIsAndroid || kIsIOS) {
      if (Env.oneSignalAppId.isNotEmpty) {
        // OneSignal App IDs are UUIDs (per the official docs). Guard against a
        // malformed value (e.g. a REST key pasted into ONESIGNAL_APP_ID)
        // silently initializing the SDK with a bogus id: skip + log instead.
        final appId = Env.oneSignalAppId;
        final looksValid = RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
          r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(appId);
        if (looksValid) {
          // Bounded: OneSignal init is a network/SDK call that can stall on
          // slow or unreachable networks; skip it rather than block startup.
          // NOT awaited: this used to block runApp() for up to 10 seconds on a
          // slow network (measured cold start: 5.75 s). Push messaging is not
          // needed to paint the first frame, so it now runs alongside it.
          unawaited(() async {
            try {
              await OneSignalService.instance
                  .initialize(appId)
                  .timeout(const Duration(seconds: 10));
              // Listeners are attached ONLY after a successful initialize: the
              // SDK discards listeners registered before init, so attaching
              // earlier would compile, run, and silently never fire.
              _registerOneSignalListeners();
              // Keeps in-app messages off the player while audio is running.
              _followPlaybackForInAppMessages();
            } catch (_) {
              // OneSignal init stalled/hung — continue without push messaging.
            }
          }());
        } else {
          AppLogger.log.w(
            'ONESIGNAL_APP_ID in .env is not a valid OneSignal App ID '
            '(UUID expected); OneSignal is not initialized.',
          );
        }
      }
    }

    // Read the Google Play Install Referrer (affiliate QR attribution) early
    // on first launch so the code is stored before the user signs in. Binding
    // to the signed-in user happens inside ClerkAuthNotifier.
    //
    // Bounded: this is a native MethodChannel call that can HANG indefinitely
    // on devices without reliable Google Play Services — the most likely cause
    // of the intermittent 2-3 minute cold-start stall at the splash screen. A
    // timeout simply skips best-effort affiliate attribution.
    if (kIsAndroid) {
      // NOT awaited either: this native channel is bounded at 5 s and its own
      // comment names it as the cause of the splash-screen stall. Best-effort
      // attribution must never hold the first frame.
      unawaited(() async {
        try {
          await ReferrerService.instance
              .readReferrer()
              .timeout(const Duration(seconds: 5));
        } catch (_) {
          // Referrer read hung (no reliable Google Play Services) — skip
          // best-effort attribution instead of stalling startup.
        }
      }());
    }

    runApp(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWith((ref) => database),
        ],
        observers: const [
          AppLoggerProviderObserver(),
        ],
        child: const Sangeet(),
      ),
    );

    // Same compile-time flag: two bounded reports, because a debug build on an
    // emulator spends its first ~60 s on startup (local playback server, plugin
    // scripts) before the home screen does any network work - a single early
    // report measured a cache nothing had asked for yet, which read as "the
    // cache is empty". The later line is the settled one. A normal build sets no
    // timer at all, and this must never delay the first frame - hence the
    // unawaited delays rather than anything on the startup path.
    if (imageCacheDiagnosticsEnabled) {
      for (final seconds in const [30, 90]) {
        unawaited(
          Future<void>.delayed(
            Duration(seconds: seconds),
            () => logImageCacheDiagnostics('after-home-load-${seconds}s'),
          ),
        );
      }
    }
  });
}

class Sangeet extends HookConsumerWidget {
  const Sangeet({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final themeMode =
        ref.watch(userPreferencesProvider.select((s) => s.themeMode));
    final locale = ref.watch(userPreferencesProvider.select((s) => s.locale));
    final accentMaterialColor =
        ref.watch(userPreferencesProvider.select((s) => s.accentColorScheme));
    final router = useMemoized(() => AppRouter(ref), []);
    final hasTouchSupport = useHasTouch();

    ref.listen(audioPlayerStreamListenersProvider, (_, __) {});
    ref.listen(bonsoirProvider, (_, __) {});
    ref.listen(connectClientsProvider, (_, __) {});
    ref.listen(serverProvider, (_, __) {});
    ref.read(serverProvider);
    ref.listen(trayManagerProvider, (_, __) {});
    ref.listen(metadataPluginsProvider, (_, __) {});
    ref.listen(metadataPluginProvider, (_, __) {});
    ref.listen(audioSourcePluginProvider, (_, __) {});
    ref.listen(metadataPluginUpdateCheckerProvider, (_, __) {});
    ref.listen(audioSourcePluginUpdateCheckerProvider, (_, __) {});

    useFixWindowStretching();
    useCloseBehavior(ref);
    useGetStoragePermissions(ref);

    // The brightness the app will ACTUALLY paint with, resolved once.
    //
    // The splash needs it: it is black in dark mode and white in light mode
    // (owner request, 2026-12-09), and it must be the same value the material
    // theme resolves to or the splash could swap colour at the moment the home
    // screen appears. `ThemeMode.system` follows the platform, everything else is
    // the listener's explicit choice.
    final effectiveBrightness = switch (themeMode) {
      ThemeMode.system => MediaQuery.platformBrightnessOf(context),
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
    };

    useEffect(() {
      if (kIsMobile) {
        HomeWidget.registerInteractivityCallback(glanceBackgroundCallback);
      }

      return () {
        /// For enabling hot reload for audio player
        if (!kDebugMode) return;
        audioPlayer.dispose();
      };
    }, []);

    // Re-check the server-side (Razorpay/web) entitlement whenever the app
    // comes back to the foreground: a purchase completed on the website
    // unlocks the app on the next resume instead of the next cold start.
    // No-op on platforms without the Clerk bridge, and while the service is
    // unconfigured (no API_BASE_URL).
    //
    // The resume also mints a fresh Clerk session token (owner's round-5 item 29).
    // Clerk's documentation defines an inactive session as one where the app is
    // "closed or stops refreshing the token", so refreshing on resume is what
    // keeps a listener who opens the app regularly from ever looking idle. It is
    // bounded and never throws; see `keepSessionActive`.
    useEffect(() {
      if (!kIsAndroid) return null;
      final listener = AppLifecycleListener(
        onResume: () {
          unawaited(EntitlementService.refreshIfConfigured());
          unawaited(keepSessionActive());
        },
      );
      return listener.dispose;
    }, const []);

    return ShadcnApp.router(
      supportedLocales: L10n.all,
      locale: locale.languageCode == "system" ? null : locale,
      localizationsDelegates: const [
        AppLocalizationsFallbackDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: router.config(),
      debugShowCheckedModeBanner: false,
      title: 'Soulful Bhakti Songs',
      builder: (context, child) {
        child = ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            dragDevices: hasTouchSupport
                ? {
                    PointerDeviceKind.touch,
                    PointerDeviceKind.stylus,
                    PointerDeviceKind.invertedStylus,
                  }
                : null,
          ),
          child: child!,
        );

        if (kIsLinux) {
          child = DragToResizeArea(
            resizeEdgeSize: 2.5,
            child: child,
          );
        }

        // Show the splash screen until the metadata plugin and local playback
        // server have finished initializing, then cross-fade to the app.
        // The splash gate enforces a minimum display time (no jarring flash)
        // and a hard timeout (the splash can never hang the app forever).
        final splashGate = ref.watch(splashGateProvider);
        final showSplash = splashGate.isLoading;
        final reduceMotion = MediaQuery.disableAnimationsOf(context);
        child = material.AnimatedSwitcher(
          duration: Duration(milliseconds: reduceMotion ? 0 : 400),
          switchInCurve: Curves.easeIn,
          switchOutCurve: Curves.easeOut,
          child: showSplash
              ? SplashScreen(brightness: effectiveBrightness)
              : material.KeyedSubtree(
                  key: const material.ValueKey('app-content'),
                  child: child,
                ),
        );

        // Free users do NOT need to log in: the app opens to the home screen
        // without any auth gate. Google sign-in is available on demand via
        // the profile dialog ("Sign In") and is required only when a user is
        // paying for a plan or is a returning paid customer.

        return child;
      },
      scaling: const AdaptiveScaling(1),
      theme: ThemeData(
        radius: .5,
        iconTheme: const IconThemeProperties(),
        colorScheme:
            colorSchemeMap[accentMaterialColor.name]?.call(ThemeMode.light) ??
                BhaktiColorSchemes.lightMaroon(),
        surfaceOpacity: .8,
        surfaceBlur: 10,
      ),
      darkTheme: ThemeData(
        radius: .5,
        iconTheme: const IconThemeProperties(),
        colorScheme:
            colorSchemeMap[accentMaterialColor.name]?.call(ThemeMode.dark) ??
                BhaktiColorSchemes.darkMaroon(),
        surfaceOpacity: .8,
        surfaceBlur: 10,
      ),
      materialTheme: material.ThemeData(
        // The same resolved value the splash uses, so they can never disagree.
        brightness: effectiveBrightness,
        splashFactory: material.NoSplash.splashFactory,
        appBarTheme: const material.AppBarTheme(
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          shadowColor: Colors.transparent,
          elevation: 0,
        ),
      ),
      themeMode: themeMode,
      shortcuts: {
        ...WidgetsApp.defaultShortcuts.map((key, value) {
          return MapEntry(
            LogicalKeySet.fromSet(key.triggers?.toSet() ?? {}),
            value,
          );
        }),
        LogicalKeySet(LogicalKeyboardKey.space): PlayPauseIntent(ref),
        LogicalKeySet(LogicalKeyboardKey.comma, LogicalKeyboardKey.control):
            NavigationIntent(router, "/settings"),
        LogicalKeySet(
          LogicalKeyboardKey.digit1,
          LogicalKeyboardKey.control,
          LogicalKeyboardKey.shift,
        ): HomeTabIntent(router, tab: HomeTabs.browse),
        LogicalKeySet(
          LogicalKeyboardKey.digit2,
          LogicalKeyboardKey.control,
          LogicalKeyboardKey.shift,
        ): HomeTabIntent(router, tab: HomeTabs.search),
        LogicalKeySet(
          LogicalKeyboardKey.digit3,
          LogicalKeyboardKey.control,
          LogicalKeyboardKey.shift,
        ): HomeTabIntent(router, tab: HomeTabs.lyrics),
        LogicalKeySet(
          LogicalKeyboardKey.digit4,
          LogicalKeyboardKey.control,
          LogicalKeyboardKey.shift,
        ): HomeTabIntent(router, tab: HomeTabs.userPlaylists),
        LogicalKeySet(
          LogicalKeyboardKey.digit5,
          LogicalKeyboardKey.control,
          LogicalKeyboardKey.shift,
        ): HomeTabIntent(router, tab: HomeTabs.userArtists),
        LogicalKeySet(
          LogicalKeyboardKey.keyW,
          LogicalKeyboardKey.control,
          LogicalKeyboardKey.shift,
        ): CloseAppIntent(),
      },
      actions: {
        ...WidgetsApp.defaultActions,
        PlayPauseIntent: PlayPauseAction(),
        NavigationIntent: NavigationAction(),
        HomeTabIntent: HomeTabAction(),
        CloseAppIntent: CloseAppAction(),
      },
    );
  }
}

/// Attaches the OneSignal listeners that turn a tapped notification or an
/// in-app message button into navigation.
///
/// Called once, immediately after a successful SDK initialize — the SDK
/// discards listeners registered before init, so attaching earlier would
/// compile, run, and silently never fire.
///
/// A tap that *launches* the app arrives before the navigator exists, so the
/// link is queued by [AppDeepLinkRouter] and replayed by `useOneSignalDeepLinks`
/// after the first frame.
///
/// Both listeners are deliberately narrow: they do nothing unless the message
/// actually carries a link, so a plain "we miss you" push still just opens the
/// app instead of pushing a blank route.
void _registerOneSignalListeners() {
  final links = AppDeepLinkRouter.instance;

  // Load the persisted inbox before anything can add to it, so the header's
  // unseen count is right on the very first frame instead of starting at zero
  // and jumping once the widget asks.
  unawaited(NotificationsStore.instance.ensureLoaded());

  OneSignalService.instance.addNotificationClickListener((event) {
    // Opening a push is also the only way a notification that arrived while the
    // app was in the BACKGROUND reaches the inbox, so record it here too.
    _recordPush(event.notification);
    // An explicit link on the notification wins; otherwise fall back to the
    // `deeplink` key set under Additional Data in the OneSignal dashboard.
    final target =
        event.result.url ?? event.notification.additionalData?['deeplink'];
    if (target is! String || target.isEmpty) return;
    final uri = Uri.tryParse(target);
    if (uri == null) return;
    links.handle(uri);
  });

  // A push that arrives while the app is in the foreground is shown by the SDK
  // without ever passing through the click handler, so this is the only place
  // such an arrival can be recorded for the notifications screen.
  OneSignalService.instance.addForegroundWillDisplayListener((event) {
    _recordPush(event.notification);
  });

  OneSignalService.instance.addInAppMessageClickListener((event) {
    final target = event.result.url;
    if (target == null || target.isEmpty) return;
    final uri = Uri.tryParse(target);
    if (uri == null) return;
    links.handle(uri);
  });

  // A trigger the dashboard can target, so a message can be scheduled for
  // "app opened" with no in-app state involved. It is the only trigger the app
  // sets itself; `addInAppMessageTrigger` is the seam for future event triggers
  // (paywall seen, first playlist, ...).
  unawaited(
      OneSignalService.instance.addInAppMessageTrigger('app_open', 'true'));

  // The four lifecycle listeners exist to make a display OBSERVABLE. Without
  // them, a message that silently never appears is indistinguishable from one
  // that was never configured - which is the difference between a tested
  // integration and a hopeful one. They report only in a verification build.
  OneSignalService.instance.addInAppMessageLifecycleListeners(
    onWillDisplay: (_) => _logInAppMessage('will_display'),
    onDidDisplay: (event) {
      _logInAppMessage('did_display');
      // An in-app message is only ever "seen" on screen, so a display is the
      // event the notifications inbox records for it.
      _recordInAppMessage(event.message.messageId);
    },
    onWillDismiss: (_) => _logInAppMessage('will_dismiss'),
    onDidDismiss: (_) => _logInAppMessage('did_dismiss'),
  );
}

/// Records a push notification in the app's notifications inbox.
///
/// Best-effort and fire-and-forget: recording must never delay or break the
/// deep-link handling that follows it. The event → entry mapping lives in
/// [AppNotification.fromPush] so it is unit-tested.
void _recordPush(OSNotification notification) {
  final entry = AppNotification.fromPush(
    notificationId: notification.notificationId,
    title: notification.title,
    body: notification.body,
    launchUrl: notification.launchUrl,
    deepLinkData: notification.additionalData?['deeplink'],
    receivedAt: DateTime.now(),
  );
  if (entry == null) return;
  unawaited(NotificationsStore.instance.add(entry));
}

/// Records an in-app message in the notifications inbox.
///
/// The SDK's `OSInAppMessage` exposes ONLY its id (onesignal_flutter 5.5.2,
/// `src/inappmessage.dart`), so no title or body can be shown — the entry is
/// deliberately generic rather than invented. [AppNotification.fromInAppMessage]
/// keeps two displays of the same message as two separate rows.
void _recordInAppMessage(String? messageId) {
  final entry = AppNotification.fromInAppMessage(
    messageId: messageId,
    receivedAt: DateTime.now(),
  );
  if (entry == null) return;
  unawaited(NotificationsStore.instance.add(entry));
}

/// Reports an in-app message lifecycle event, in a verification build only.
///
/// `[OSDIAG]` is what a verification run greps for: a message that displays
/// logs `iam_did_display`, a message suppressed by the player logs nothing, and
/// a broken integration logs nothing at all - so the presence of these lines,
/// not the absence of errors, is the proof.
void _logInAppMessage(String event) {
  if (!oneSignalVerifyEnabled) return;
  debugPrint('[OSDIAG] iam_$event');
}

/// Keeps in-app messages off the player while audio is actually running.
///
/// `setInAppMessagesPaused` has been in the wrapper since the SDK was added,
/// with exactly this intent in its doc comment, but nothing ever called it - so
/// a dashboard message could cover the transport controls mid-song. Following
/// the player's own stream means the flag tracks reality (a paused track does
/// NOT suppress messages) and needs no route observer, which this app has not
/// got.
///
/// The subscription lives for the process lifetime, like the notification
/// listeners above, so it is deliberately never cancelled.
void _followPlaybackForInAppMessages() {
  audioPlayer.playingStream.listen((playing) {
    unawaited(OneSignalService.instance.setInAppMessagesPaused(playing));
  });
}
