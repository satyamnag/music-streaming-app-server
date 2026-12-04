import 'package:sangeet/collections/routes.dart';
import 'package:sangeet/services/logger/logger.dart';
import 'package:sangeet/services/pending_track_open.dart';

/// Routes `sangeet://` deep links to the matching screen.
///
/// Three sources produce these links, and they arrive at very different times:
///
///  * a push notification tap (`OneSignal.Notifications.addClickListener`),
///  * an in-app message button (`InAppMessageClickEvent.result.url`),
///  * an OS-delivered link (a shared track, or another app's intent).
///
/// ## What a track link does now
/// `sangeet://track/<id>` opens the FULL-SCREEN player for that track, not the
/// track's detail page: the link is what a listener receives when a friend
/// shares a song, so it must land on the player with the song running. The work
/// is handed to [PendingTrackOpen], which also covers the cold-start case — the
/// link can arrive before `rootNavigatorKey` has a context, and it is replayed
/// once the root page's player panel exists (see `usePendingTrackOpen`). That is
/// why this class no longer keeps its own queue or needs a navigator: there is
/// exactly one queue, in the object that knows how to service it.
///
/// Only `sangeet://track/<id>` is routed. `AlbumRoute` additionally requires a
/// hydrated album object (see `AlbumRouteArgs.album`), so an album link cannot
/// be served from an id alone; it is logged rather than routed to a wrong
/// screen.
class AppDeepLinkRouter {
  AppDeepLinkRouter._internal();

  static final AppDeepLinkRouter instance = AppDeepLinkRouter._internal();

  /// Routes [uri], or queues it when the player is not ready yet.
  void handle(Uri uri) => _navigate(uri);

  /// Replays a link queued by a cold start. Safe to call repeatedly; a link is
  /// only cleared once it has actually been delivered.
  void flushPending() {
    PendingTrackOpen.instance.flush();
  }

  void _navigate(Uri uri) {
    // `sangeet://track/<id>` parses as host `track` with path `/id`, so the
    // scheme's first segment lives in `host`, not `pathSegments`.
    final segments = uri.host.isEmpty
        ? uri.pathSegments
        : <String>[uri.host, ...uri.pathSegments];

    if (segments.length < 2 || segments[1].isEmpty) {
      AppLogger.log.w('Deep link ignored (unrecognised shape): $uri');
      return;
    }

    switch (segments[0]) {
      case 'track':
        PendingTrackOpen.instance.request(segments[1]);
      default:
        AppLogger.log.w('Deep link ignored (unknown target): $uri');
    }
  }
}
