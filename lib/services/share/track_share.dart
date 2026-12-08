import 'dart:ui' show Rect;

import 'package:share_plus/share_plus.dart';
import 'package:sangeet/models/metadata/metadata.dart';

/// Builds and sends the share text for a track.
///
/// ## What the message has to do
/// Two audiences, and the message must serve both without a dead end:
///
///  1. **Someone who already has the app.** Tapping the web link opens the
///     track's page, which hands off to the app (`sangeet://track/<id>`); the
///     app opens the FULL-SCREEN player for that track.
///  2. **Someone who does NOT have the app yet.** The Play Store line carries
///     the track id in the install referrer (`referrer=utm_term%3D<id>`), so
///     after they install and open the app for the first time it opens the
///     full-screen player for THIS track (`ReferrerService` +
///     `usePendingTrackOpen`).
///
/// That second path is why the Play URL is not just the bare listing: without
/// the referrer a fresh install lands on Home and the shared track is lost.
///
/// ## The referral must not be clobbered
/// The affiliate program already uses the same referrer string with
/// `utm_source=<code>`. A share link therefore deliberately uses **only**
/// `utm_term`: a listener sharing a song is not an affiliate referral, and
/// emitting a second `utm_source` here could hand someone else's commission to
/// the sharer. When both parameters DO arrive in one referrer (an affiliate link
/// that also names a track), `ReferrerBridge` parses them together, so the share
/// is opened AND the referral is credited.
class TrackShare {
  const TrackShare._();

  /// The app's Play Store id, matching `applicationId` in
  /// `android/app/build.gradle`.
  static const String playStorePackageId = 'com.soulfulbhakti.app';

  /// Public web app, where `/t/<id>` is the track's share landing page.
  static const String webBaseUrl = 'https://www.soulfulbhakti.com';

  /// Play Store listing URL for this app (no referrer).
  static String get playStoreUrl =>
      'https://play.google.com/store/apps/details?id=$playStorePackageId';

  /// Play Store listing that tells a FRESH install which track was shared.
  ///
  /// The referrer value is percent-encoded (`utm_term%3D<id>`), which is what
  /// Google Play expects in the `referrer` query parameter; it comes back to the
  /// app verbatim through the Install Referrer API and `ReferrerBridge` decodes
  /// it before parsing.
  static String installUrlFor(SangeetTrackObject track) {
    final referrer = Uri.encodeComponent('utm_term=${track.id}');
    return '$playStoreUrl&referrer=$referrer';
  }

  /// The web landing page for [track] (openable in any browser).
  static String webUrlFor(SangeetTrackObject track) =>
      '$webBaseUrl/t/${Uri.encodeComponent(track.id)}';

  /// Deep link that opens [track] directly when the app is installed.
  ///
  /// Uses the `sangeet` scheme declared in `AndroidManifest.xml`. Still emitted
  /// by the app's own notification links; the share message uses the web page
  /// instead (see [messageFor]) because a custom scheme is not tappable in most
  /// messaging apps.
  static String deepLinkFor(SangeetTrackObject track) =>
      'sangeet://track/${Uri.encodeComponent(track.id)}';

  /// Shown in place of an artist we do not actually know, so a shared track
  /// reads as a recommendation from the app instead of "— Unknown Artist".
  static const String brandName = 'Soulful Bhakti Songs';

  /// The placeholder `lib/models/metadata/track.dart` synthesises for a local
  /// file with no artist tag: `SangeetSimpleArtistObject(id: "unknown", name:
  /// "Unknown Artist", ...)`. It is a UI label, not a real artist, and it must
  /// not travel into a share message.
  static const String _unknownArtistPlaceholder = 'unknown artist';

  /// The message body shared for [track].
  ///
  /// Kept free of any trailing punctuation that a messaging app might mangle,
  /// and written so the first line alone still says what the song is - the
  /// preview in WhatsApp and similar shows only the first line.
  static String messageFor(SangeetTrackObject track) {
    final title = track.name.trim().isEmpty ? 'this track' : track.name.trim();

    final names = track.artists
        .map((a) => a.name.trim())
        .where((n) => n.isNotEmpty)
        .toList();
    final known = names
        .where((n) => n.toLowerCase() != _unknownArtistPlaceholder)
        .toList();

    // Two distinct degenerate cases, deliberately not merged:
    //  * no artist information at all  -> omit the dash entirely, because an em
    //    dash with nothing after it reads as a broken message;
    //  * only the "Unknown Artist" placeholder -> show the app's name, so the
    //    message still reads as a recommendation.
    final artist =
        known.isNotEmpty ? known.join(', ') : (names.isEmpty ? '' : brandName);

    final buffer = StringBuffer()
      ..writeln('🎵 $title${artist.isEmpty ? '' : ' — $artist'}')
      ..writeln()
      ..writeln('Listen on Soulful Bhakti Songs:')
      // The web page works for everyone, and hands off to the app when it is
      // installed.
      ..writeln(webUrlFor(track))
      ..writeln()
      ..writeln('Get the app:')
      // The install link names the track, so a fresh install opens the player
      // for it instead of landing on Home.
      ..write(installUrlFor(track));

    return buffer.toString();
  }

  /// Shares [track] through the platform share sheet.
  ///
  /// [sharePositionOrigin] is required on iPad, where the sheet is presented as
  /// a popover and UIKit needs a rectangle to anchor it to; without one the call
  /// throws on that platform. It is optional so phone callers can omit it.
  static Future<void> shareTrack(
    SangeetTrackObject track, {
    Rect? sharePositionOrigin,
  }) {
    return SharePlus.instance.share(
      ShareParams(
        text: messageFor(track),
        subject: track.name.trim().isEmpty
            ? 'Listen on Soulful Bhakti Songs'
            : '${track.name.trim()} on Soulful Bhakti Songs',
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
  }
}
