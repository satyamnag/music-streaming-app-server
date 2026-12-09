import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:sangeet/provider/server/routes/connect.dart';
import 'package:sangeet/provider/server/routes/playback.dart';
import 'package:sangeet/provider/server/routes/supabase_data.dart';
import 'package:sangeet/provider/user_preferences/user_preferences_provider.dart';

final serverRouterProvider = Provider((ref) {
  final playbackRoutes = ref.watch(serverPlaybackRoutesProvider);
  final connectRoutes = ref.watch(serverConnectRoutesProvider);
  final supabaseRoutes = ServerSupabaseDataRoutes(ref);

  final router = Router();

  router.get("/ping", (Request request) => Response.ok("pong"));

  // Playback proxy
  router.head("/stream/<trackId>", playbackRoutes.headStreamTrackId);
  router.get("/stream/<trackId>", playbackRoutes.getStreamTrackId);

  router.get("/playback/toggle-playback", playbackRoutes.togglePlayback);
  router.get("/playback/previous", playbackRoutes.previousTrack);
  router.get("/playback/next", playbackRoutes.nextTrack);

  // Supabase data endpoints
  router.get("/supabase/tracks", supabaseRoutes.getTracks);
  router.get("/supabase/tracks/<id>", supabaseRoutes.getTrack);
  router.get("/supabase/lyrics/<id>", supabaseRoutes.getLyrics);
  // The facts behind the (i) dialog (title, duration, released, YouTube,
  // channel, writer, composer) for one track.
  router.get("/supabase/track-info/<id>", supabaseRoutes.getTrackInfo);
  // Admin-uploaded phone wallpapers for one track (on demand).
  router.get(
      "/supabase/track-wallpapers/<id>", supabaseRoutes.getTrackWallpapers);
  router.get("/supabase/search", supabaseRoutes.search);
  router.get("/supabase/admin-albums", supabaseRoutes.getAdminAlbums);
  router.get("/supabase/specials", supabaseRoutes.getSpecials);
  router.get("/supabase/home-wallpaper", supabaseRoutes.getHomeWallpaper);
  // Social icons for the bottom of the About screen (item 24). Same app_settings
  // key/value store as the wallpaper, so no migration was needed.
  router.get("/supabase/social-links", supabaseRoutes.getSocialLinks);
  // Which carousel banners, deity chips, albums and tracks were published in the
  // last 48 hours, so the NEW badge can be drawn on them (owner, 2026-12-09). One
  // id set per surface, cached, so no catalogue model had to grow a date field.
  router.get("/supabase/new-arrivals", supabaseRoutes.getNewArrivals);
  // The admin's "push to the end of Newest Arrivals" list (owner, 2026-12-09). Read
  // from the same app_settings key the admin server writes.
  router.get("/supabase/newest-order", supabaseRoutes.getNewestOrder);
  // Ringtone paths for one track, fetched when the ringtone sheet opens (item 25):
  // the short clip, plus the optional full-length MP3 the picker cuts windows from.
  router.get("/supabase/ringtone-sources/<trackId>",
      supabaseRoutes.getRingtoneSources);
  router.get(
      "/supabase/featured-playlists", supabaseRoutes.getFeaturedPlaylists);
  router.get("/supabase/stream/<id>", supabaseRoutes.getStreamUrl);
  router.get("/supabase/browse/sections", supabaseRoutes.getBrowseSections);
  router.get("/supabase/browse/sections/<id>/items",
      supabaseRoutes.getBrowseSectionItems);
  router.get("/supabase/playlists/<id>", supabaseRoutes.getPlaylist);
  router.get(
      "/supabase/playlists/<id>/tracks", supabaseRoutes.getPlaylistTracks);
  router.get("/supabase/user-playlists", supabaseRoutes.getUserPlaylists);
  // The same device playlists in the consented-upload shape
  // (`{playlists: [{name, trackIds}]}`) — see UserDataSync.syncPlaylists.
  router.get(
      "/supabase/user-playlists/export", supabaseRoutes.exportUserPlaylists);
  router.post("/supabase/api/playlists", supabaseRoutes.createUserPlaylist);
  router.post(
      "/supabase/api/playlists/<id>/songs", supabaseRoutes.addUserPlaylistSong);
  router.delete(
      "/supabase/api/playlists/<id>", supabaseRoutes.deleteUserPlaylist);
  router.delete("/supabase/api/playlists/<playlistId>/songs/<trackId>",
      supabaseRoutes.removeUserPlaylistSong);
  router.get("/supabase/artists", supabaseRoutes.getArtists);
  router.get("/supabase/albums", supabaseRoutes.getAlbums);
  router.get("/supabase/albums/<id>", supabaseRoutes.getAlbum);
  router.get("/supabase/albums/<id>/tracks", supabaseRoutes.getAlbumTracks);
  router.get("/supabase/artists/<id>", supabaseRoutes.getArtist);
  router.get(
      "/supabase/artists/<id>/top-tracks", supabaseRoutes.getArtistTopTracks);
  router.get("/supabase/users/me", supabaseRoutes.getUserMe);
  router.get("/supabase/liked-songs/supabase", supabaseRoutes.getLikedSongs);
  router.post("/supabase/liked-songs", supabaseRoutes.addLikedSong);
  // Restores the account's likes in one local write (item 18). Registered as a
  // POST, so it cannot collide with the DELETE below.
  router.post(
      "/supabase/liked-songs/bulk", supabaseRoutes.addLikedSongsBulk);
  router.delete(
      "/supabase/liked-songs/<trackId>", supabaseRoutes.removeLikedSong);

  // Global play tracking (Top Trending)
  router.post("/supabase/plays", supabaseRoutes.recordPlay);
  router.get("/supabase/plays/trending", supabaseRoutes.getPlayCounts);

  // Admin sequencing for the "<Language> Songs" shelves (migration 065). Read-only
  // here: the order is written from the web admin through the service role.
  router.get("/supabase/language-orders", supabaseRoutes.getLanguageOrders);

  // Referral / affiliate program
  router.get(
      "/supabase/referrals/<userId>/code", supabaseRoutes.getReferralCode);
  router.post("/supabase/referrals/attribute",
      supabaseRoutes.recordReferralAttribution);
  router.get("/supabase/referrals/<userId>/summary",
      supabaseRoutes.getReferralSummary);

  // Coupon affiliate program (attribution-only codes)
  router.post("/supabase/coupons/validate", supabaseRoutes.validateCoupon);
  router.post("/supabase/coupons/redeem", supabaseRoutes.redeemCoupon);
  router.post("/supabase/referrers/bind", supabaseRoutes.bindReferrer);

  // Remote control (what the "Connect" feature drives). Mounted ONLY when the
  // user has enabled Connect:
  //
  //  * with Connect off the socket is bound to loopback, so no other device can
  //    reach this route anyway - leaving it mounted is attack surface with no
  //    purpose;
  //  * and mounting it unconditionally is what produced the alarming
  //    "Allow 127.0.0.1:PORT to connect?" dialog, because ANY loopback client
  //    (the app's own web surface among them) could knock on it and trigger the
  //    approval prompt.
  //
  // The preference is read once, exactly like server.dart reads it to choose the
  // bind address, so the route and the bind cannot disagree.
  final enableConnect = ref.read(userPreferencesProvider).enableConnect;
  if (enableConnect) {
    router.all("/ws", connectRoutes.websocket);
  }

  return router;
});
