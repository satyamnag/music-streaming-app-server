import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import 'package:sangeet/services/app_deep_link_router.dart';
import 'package:sangeet/services/logger/logger.dart';

/// Hands OS-delivered `sangeet://` links to [AppDeepLinkRouter].
///
/// ## Why this was missing
/// `app_links` was listed in `pubspec.yaml` and the manifest declared the
/// `sangeet` scheme, but NOTHING subscribed to the platform's links. So an
/// intent from another app (the web `/t/<id>` page's hand-off, a share sheet, a
/// launcher shortcut) launched `MainActivity` and then did nothing at all: the
/// app simply opened on Home. Only OneSignal's own click listener had a path in.
///
/// Two sources, both handled:
///
///  * [AppLinks.getInitialLink] — the link that LAUNCHED the process. This is the
///    cold-start case, and it must be read once: the stream does not replay it.
///  * [AppLinks.uriLinkStream] — links delivered while the app is running.
///
/// Both are forwarded to the same router the notification taps use, so a track
/// link opens the full-screen player through exactly one code path
/// (`PendingTrackOpen`, which also covers "the navigator does not exist yet").
///
/// Every call is guarded: a platform that does not implement links, a malformed
/// URI or a plugin failure must never break startup.
void useAppLinks() {
  useEffect(() {
    AppLinks? links;
    StreamSubscription<Uri>? subscription;
    try {
      links = AppLinks();
    } catch (error) {
      AppLogger.log.w('app_links unavailable: $error');
      return null;
    }

    void deliver(Uri uri) {
      try {
        AppDeepLinkRouter.instance.handle(uri);
      } catch (error, stack) {
        AppLogger.reportError(error, stack, 'app_links deliver');
      }
    }

    // Cold start: the link that opened the app.
    unawaited(
      links.getInitialLink().then((uri) {
        if (uri != null) deliver(uri);
      }).catchError((Object error) {
        AppLogger.log.w('getInitialLink failed: $error');
      }),
    );

    // Warm: links delivered to the running app.
    try {
      subscription = links.uriLinkStream.listen(
        deliver,
        onError: (Object error) =>
            AppLogger.log.w('uriLinkStream error: $error'),
      );
    } catch (error) {
      AppLogger.log.w('uriLinkStream unavailable: $error');
    }

    return () {
      unawaited(subscription?.cancel());
    };
  }, const []);
}
