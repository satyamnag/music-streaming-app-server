import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:onesignal_flutter/onesignal_flutter.dart';

/// Whether this build reports in-app message activity to logcat.
///
/// A compile-time constant, so a normal build costs nothing: the `[OSDIAG]`
/// lines collapse to a `false` check. Only a build compiled with
/// `--dart-define=ONESIGNAL_VERIFY=true` (a verification build - the release
/// workflow refuses nothing here, so such an artifact must not be uploaded to
/// Play) turns on the SDK's verbose log and the lifecycle reporting.
const bool oneSignalVerifyEnabled = bool.fromEnvironment('ONESIGNAL_VERIFY');

/// Centralized wrapper around the OneSignal Flutter SDK.
///
/// All OneSignal interactions in the app MUST go through this class so the
/// SDK surface is isolated in one place (easier to test, update, and audit).
/// Follows the OneSignal Flutter integration guide: initialized once at app
/// startup; push permission is requested from an explicit user action (after
/// sign-in and from the profile popup), never silently at launch.
class OneSignalService {
  OneSignalService._internal();

  static final OneSignalService instance = OneSignalService._internal();

  bool _isInitialized = false;

  /// Completes when the NATIVE SDK is actually usable, not merely when
  /// [initialize]'s Dart call returned.
  ///
  /// ## Why this exists (measured, not guessed)
  /// `OneSignal.initialize(appId)` resolves as soon as the platform has *started*
  /// initialising. Every in-app-message API (`InAppMessages.addTrigger`, `.paused`,
  /// `.addClickListener`, the lifecycle listeners) then routes to the native
  /// `getInAppMessages()`, which calls OneSignal's own `waitForInit` - and
  /// **parks the Android main thread** until that init finishes. Calling them
  /// straight after `initialize()` therefore froze the UI thread for 36-66 s and
  /// produced a real "isn't responding" ANR, proved by the main-thread stack in
  /// `/data/anr`:
  ///
  ///   "main" TimedWaiting
  ///     at com.onesignal.internal.c.waitForInit
  ///     at com.onesignal.internal.c.getServiceWithFeatureGate
  ///     at com.onesignal.internal.c.getInAppMessages
  ///     at io.flutter.plugin.common.MethodChannel$IncomingMethodCallHandler.onMessage
  ///
  /// So no in-app-message call may be made until readiness is observed.
  final Completer<void> _ready = Completer<void>();

  /// Fires once the SDK is genuinely ready (or after a bounded fallback).
  Future<void> get whenReady => _ready.future;

  /// How long to wait for a real readiness signal before allowing the calls anyway.
  ///
  /// The signal is the first push-subscription callback; on a device with no
  /// network or no permission that may never arrive, and waiting forever would
  /// silently disable in-app messages for that session. By this point init has
  /// either finished or failed, so the native call cannot park the main thread
  /// for long.
  static const Duration readyFallback = Duration(seconds: 20);

  /// Whether readiness was OBSERVED from the SDK (the first push-subscription
  /// callback) rather than assumed when [_ready]'s fallback timer expired.
  ///
  /// This distinction is what makes the background ANR impossible: see
  /// [_runInAppCall].
  bool _readyFromSignal = false;

  /// Whether the app currently has a window on screen.
  ///
  /// Starts optimistic: on the normal launch path the activity is resumed and
  /// there is a Flutter engine attached. The lifecycle listener installed by
  /// [observeAppLifecycle] corrects it on the first real event.
  bool _isForeground = true;

  AppLifecycleListener? _lifecycle;

  /// In-app-message work that was skipped because the process was in the
  /// background, replayed on the next resume so nothing is silently lost.
  final List<Future<void> Function()> _deferredInAppCalls = [];

  /// The most recent [setInAppMessagesPaused] request, re-applied on resume.
  bool? _pausedRequested;

  void _markReady({required bool fromSignal}) {
    if (_ready.isCompleted) return;
    _readyFromSignal = fromSignal;
    _ready.complete();
  }

  /// Starts tracking whether the app is in the foreground.
  ///
  /// Safe to call more than once. Runs from [initialize] as well, so callers do
  /// not have to remember it, and swallows a missing bindings instance (unit
  /// tests construct the service without one).
  void observeAppLifecycle() {
    if (_lifecycle != null) return;
    try {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state != null) {
        _isForeground = state == AppLifecycleState.resumed;
      }
      _lifecycle = AppLifecycleListener(
        onShow: _onForeground,
        onResume: _onForeground,
        onPause: _onBackground,
        onHide: _onBackground,
        onDetach: _onBackground,
      );
    } catch (_) {
      // No widgets binding (tests): keep the optimistic default.
    }
  }

  void _onForeground() {
    _isForeground = true;
    final pending = List<Future<void> Function()>.from(_deferredInAppCalls);
    _deferredInAppCalls.clear();
    for (final call in pending) {
      unawaited(() async {
        try {
          await call();
        } catch (_) {
          // Best-effort: a skipped call that fails on replay must not throw into
          // the lifecycle callback.
        }
      }());
    }
    final paused = _pausedRequested;
    if (paused != null) unawaited(_applyPaused(paused));
  }

  void _onBackground() => _isForeground = false;

  /// Runs [action] only when touching the in-app-message service is safe.
  ///
  /// ## Why this is not just [whenReady]
  /// [whenReady] completes either because the SDK actually finished initialising
  /// or because [readyFallback] expired. In the second case the native side may
  /// still be initialising, and ANY in-app-message call then parks the Android
  /// main thread inside OneSignal's `waitForInit`. That is exactly the stack
  /// recorded for the background ANR on 2026-12-09 (`/data/anr`, process started
  /// by `SystemJobService`, thread "main" TimedWaiting in `waitForInit`):
  ///
  ///   "main" TimedWaiting
  ///     at com.onesignal.internal.c.waitForInit
  ///     at com.onesignal.internal.c.getInAppMessages
  ///     at io.flutter.plugin.common.MethodChannel$IncomingMethodCallHandler.onMessage
  ///
  /// So a call is allowed when readiness was OBSERVED, or when the app is in the
  /// foreground. A backgrounded process cannot display an in-app message at all,
  /// so there the work is dropped and replayed on the next resume.
  Future<void> _runInAppCall(
    Future<void> Function() action, {
    bool deferWhileBackgrounded = true,
  }) async {
    if (!_isInitialized) return;
    await whenReady;
    if (!_readyFromSignal && !_isForeground) {
      if (deferWhileBackgrounded) _deferredInAppCalls.add(action);
      return;
    }
    await action();
  }

  /// Whether [initialize] has completed. The in-app-message and trigger
  /// methods below are no-ops until then: the SDK has no app context before
  /// init, and calling into it would throw inside a widget build path.
  bool get isInitialized => _isInitialized;

  /// A real, server-assigned push subscription ID is non-empty and does not
  /// start with the SDK's `local-` placeholder (which is assigned before the
  /// device registers with OneSignal's servers).
  static bool isRegisteredId(String? id) =>
      id != null && id.isNotEmpty && !id.startsWith('local-');

  /// Initializes the OneSignal SDK. Safe to call multiple times; only the
  /// first call performs initialization.
  Future<void> initialize(String appId) async {
    if (_isInitialized || appId.isEmpty) return;
    OneSignal.Debug.setLogLevel(
      oneSignalVerifyEnabled ? OSLogLevel.verbose : OSLogLevel.warn,
    );
    await OneSignal.initialize(appId);
    _isInitialized = true;
    // The SDK is now started but NOT necessarily finished. Observe the push
    // subscription: the first change means the native side has completed its
    // initialisation, which is the only reliable "safe to touch in-app messages"
    // signal available without making one of the very calls we are avoiding.
    try {
      OneSignal.User.pushSubscription.addObserver((_) => _markReady(fromSignal: true));
    } catch (_) {
      // Never let observer plumbing break startup; the fallback timer covers it.
    }
    // Fallback: if no subscription callback ever arrives (offline, permission
    // denied, or no subscription yet), allow the in-app calls after a bounded wait.
    Timer(readyFallback, () => _markReady(fromSignal: false));
    // Track foreground state so the in-app-message gate in [_runInAppCall] can
    // refuse to touch the native service from a backgrounded process.
    observeAppLifecycle();
    if (oneSignalVerifyEnabled) {
      // Proof from the device that the SDK came up: a verification run greps
      // logcat for this line.
      debugPrint('[OSDIAG] sdk_initialized app_id_suffix=${appId.substring(appId.length - 4)}');
    }
  }

  /// Opts the user into push notifications. Does not necessarily prompt for
  /// permission — the permission request is handled by [requestPermission].
  Future<void> optIn() async {
    await OneSignal.User.pushSubscription.optIn();
  }

  /// Current push subscription ID, or null if not yet assigned.
  String? get pushSubscriptionId => OneSignal.User.pushSubscription.id;

  /// Registers a listener that fires whenever the push subscription changes
  /// (e.g. a real server-assigned ID arrives). The listener is retained by the
  /// caller — the SDK stores observers weakly.
  void addPushSubscriptionObserver(OnPushSubscriptionChangeObserver observer) {
    OneSignal.User.pushSubscription.addObserver(observer);
  }

  /// Requests push notification permission. This is the ONLY place the app may
  /// prompt for permission. With [fallbackToSettings] the user is sent to the
  /// system notification settings after a denial, giving a re-enable path
  /// instead of a permanent silent drop.
  Future<bool> requestPermission({bool fallbackToSettings = false}) {
    return OneSignal.Notifications.requestPermission(fallbackToSettings);
  }

  /// Whether the app currently has push-notification permission.
  ///
  /// Reads the SDK's cached answer (`OneSignal.Notifications.permission`, which
  /// the plugin documents as "whether this app has push notification
  /// permission" and keeps in step with the OS through its own permission
  /// observer), so the profile screen's switch can show the REAL state instead
  /// of a local guess that survives a trip to the system settings.
  bool get hasPushPermission => OneSignal.Notifications.permission;

  /// Fires whenever the push-notification permission changes — including a
  /// change made outside the app in the system settings. The caller keeps the
  /// observer alive; [removePermissionObserver] unregisters it.
  void addPermissionObserver(OnNotificationPermissionChangeObserver observer) {
    OneSignal.Notifications.addPermissionObserver(observer);
  }

  /// Unregisters an observer added by [addPermissionObserver].
  void removePermissionObserver(
    OnNotificationPermissionChangeObserver observer,
  ) {
    OneSignal.Notifications.removePermissionObserver(observer);
  }

  /// Associates the current user with an external identifier (e.g. the Clerk
  /// user id) for cross-device messaging.
  Future<void> login(String externalId) => OneSignal.login(externalId);

  /// Removes the external identifier association.
  Future<void> logout() => OneSignal.logout();

  /// Subscribes an email address on the current user.
  Future<void> setEmail(String email) => OneSignal.User.addEmail(email);

  /// Subscribes an SMS number on the current user.
  Future<void> setSms(String smsNumber) => OneSignal.User.addSms(smsNumber);

  /// Sets a tag on the current user.
  Future<void> setTag(String key, dynamic value) =>
      OneSignal.User.addTagWithKey(key, value);

  /// Adds a trigger that can control in-app message display.
  ///
  /// A no-op before [initialize]: the SDK has no app context yet, and a trigger
  /// set early would be discarded.
  Future<void> addInAppMessageTrigger(String key, String value) async {
    if (!_isInitialized) return;
    // Never touch the in-app-message service before the native SDK is ready: doing
    // so parks the Android main thread inside OneSignal's waitForInit (see
    // [_runInAppCall]).
    await _runInAppCall(() async {
      await OneSignal.InAppMessages.addTrigger(key, value);
      if (oneSignalVerifyEnabled) {
        debugPrint('[OSDIAG] iam_trigger_set $key=$value');
      }
    });
  }

  /// Removes a trigger, so a message keyed on it stops being eligible.
  Future<void> removeInAppMessageTrigger(String key) async {
    if (!_isInitialized) return;
    await _runInAppCall(() async {
      await OneSignal.InAppMessages.removeTrigger(key);
      if (oneSignalVerifyEnabled) {
        debugPrint('[OSDIAG] iam_trigger_removed $key');
      }
    });
  }

  /// Pauses or resumes in-app message display for the whole app. Used to keep
  /// a message from covering the player while audio is running.
  ///
  /// The SDK persists this flag itself, so it survives navigation; it does NOT
  /// survive a process restart, which is why `main()` re-applies it from the
  /// player's own state at startup.
  Future<void> setInAppMessagesPaused(bool paused) async {
    if (!_isInitialized) return;
    _pausedRequested = paused;
    // Not queued for replay: this is a STATE setter, and [_onForeground] applies
    // the latest requested value itself. Queueing it too would apply a stale
    // value after a newer one.
    await _runInAppCall(
      () => _applyPaused(paused),
      deferWhileBackgrounded: false,
    );
  }

  Future<void> _applyPaused(bool paused) async {
    await OneSignal.InAppMessages.paused(paused);
    if (oneSignalVerifyEnabled) {
      debugPrint('[OSDIAG] iam_paused=${paused ? 'true' : 'false'}');
    }
  }

  /// Fires when the user taps a push notification or one of its action
  /// buttons. The notification's custom payload is on
  /// [OSNotificationClickEvent.notification]`additionalData`; an explicit
  /// link is on `event.result.url`.
  ///
  /// Registered once at startup. The SDK keeps this listener for the process
  /// lifetime, so there is no matching remove call here.
  void addNotificationClickListener(OnNotificationClickListener listener) {
    OneSignal.Notifications.addClickListener(listener);
  }

  /// Fires when a notification arrives while the app is in the foreground,
  /// before it is shown. The handler may call `event.preventDefault()` to keep
  /// it out of the shade, or `event.notification.display()` to show it later.
  void addForegroundWillDisplayListener(
    OnNotificationWillDisplayListener listener,
  ) {
    OneSignal.Notifications.addForegroundWillDisplayListener(listener);
  }

  /// Fires when a user taps a button or image inside an in-app message. The
  /// action's identifier and link are on `event.result` (`actionId`, `url`).
  void addInAppMessageClickListener(OnClickInAppMessageListener listener) {
    if (!_isInitialized) return;
    // Deferred until the native SDK is ready, for the reason documented on
    // [_runInAppCall]: this call routes to the in-app-message service, which
    // blocks the Android main thread while OneSignal is still initialising.
    unawaited(_runInAppCall(() async {
      OneSignal.InAppMessages.addClickListener(listener);
    }));
  }

  /// Registers the four in-app message lifecycle listeners. Each is optional;
  /// pass only the ones the caller needs.
  ///
  /// The SDK stores these separately (not as one listener object), which is why
  /// this wrapper exists rather than exposing four methods.
  void addInAppMessageLifecycleListeners({
    OnWillDisplayInAppMessageListener? onWillDisplay,
    OnDidDisplayInAppMessageListener? onDidDisplay,
    OnWillDismissInAppMessageListener? onWillDismiss,
    OnDidDismissInAppMessageListener? onDidDismiss,
  }) {
    if (!_isInitialized) return;
    // Deferred as one unit until the native SDK is ready - every one of these four
    // routes to the in-app-message service, which blocks the Android main thread
    // inside waitForInit while init is still in flight (see [_runInAppCall]).
    unawaited(_runInAppCall(() async {
      if (onWillDisplay != null) {
        OneSignal.InAppMessages.addWillDisplayListener(onWillDisplay);
      }
      if (onDidDisplay != null) {
        OneSignal.InAppMessages.addDidDisplayListener(onDidDisplay);
      }
      if (onWillDismiss != null) {
        OneSignal.InAppMessages.addWillDismissListener(onWillDismiss);
      }
      if (onDidDismiss != null) {
        OneSignal.InAppMessages.addDidDismissListener(onDidDismiss);
      }
    }));
  }
}
