import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:sangeet/collections/routes.dart';
import 'package:sangeet/collections/routes.gr.dart';
import 'package:sangeet/modules/monetization/premium_access.dart';
import 'package:sangeet/modules/player/player_overlay.dart';
import 'package:sangeet/provider/audio_player/audio_player.dart';
import 'package:sangeet/provider/home_tracks/home_tracks.dart';
import 'package:sangeet/services/logger/logger.dart';
import 'package:sangeet/services/pending_track_open.dart';

/// Delivers "open this track in the full-screen player" requests.
///
/// A shared link reaches the app in one of two ways, and both can arrive before
/// the UI can service them:
///
///  * **Fresh install** — the Play install referrer carries `utm_term=<trackId>`.
///    It is read during startup (`ReferrerService`), long before the first frame.
///  * **App already installed** — a `sangeet://track/<id>` intent. Android can
///    deliver it while the process is still starting.
///
/// [PendingTrackOpen] holds such a request. This hook registers the deliverer that
/// services it (now, and for every later request while the app is running):
///
///  1. find the track in the catalogue (which awaits the in-app server, so a cold
///     start resolves it rather than failing),
///  2. start it — the same `load(autoPlay: true)` every play button uses, so the
///     premium/sign-in gate applies exactly as it does elsewhere,
///  3. open the player panel.
///
/// When playback is not permitted (signed out, or a paid track on a free plan)
/// the track's own screen is opened instead. That screen carries the sign-in and
/// paywall gates, so the listener gets the existing prompt rather than a player
/// panel that silently refuses to play, and the link is still not a dead end.
void usePendingTrackOpen(WidgetRef ref) {
  useEffect(() {
    // Deferred by one frame: opening the panel during build would mutate the
    // panel while the first stack is still assembling.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      PendingTrackOpen.instance.attach((trackId) => _deliver(ref, trackId));
    });
    return PendingTrackOpen.instance.detach;
  }, const []);
}

Future<void> _deliver(WidgetRef ref, String trackId) async {
  try {
    final tracks = await ref.read(homeTracksProvider.future);
    final track = tracks.firstWhereOrNull((t) => t.id == trackId);
    if (track == null) {
      AppLogger.log
          .w('Shared track $trackId is not in the catalogue; ignored.');
      return;
    }

    // The same gate every other entry point uses. When it says no, the track
    // screen is the honest destination: it shows the sign-in/paywall prompt.
    if (!PremiumAccess.isPlaybackAllowed(ref)) {
      _openTrackScreen(trackId);
      return;
    }

    await ref.read(audioPlayerProvider.notifier).load([track], autoPlay: true);

    final controller = ref.read(playerOverlayControllerProvider);
    // `isAttached` is false when the layout in use has no sliding panel (the
    // expanded/desktop player has none), and calling open() on it would throw.
    if (!controller.isAttached) {
      _openTrackScreen(trackId);
      return;
    }
    if (!controller.isPanelOpen) {
      await controller.open();
    }
  } catch (error, stack) {
    // A link must never be able to break startup.
    AppLogger.reportError(error, stack, 'pending track open');
  }
}

void _openTrackScreen(String trackId) {
  final context = rootNavigatorKey.currentContext;
  if (context == null) return;
  context.navigateTo(TrackRoute(trackId: trackId));
}
