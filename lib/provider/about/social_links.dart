import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:sangeet/services/audio_player/audio_player.dart';
import 'package:sangeet/services/dio/dio.dart';

/// One social icon the admin configured for the About screen.
typedef SocialLink = ({String platform, String url});

/// The upper bound on icons this client will render.
///
/// The admin UI caps the list too; this is the client's own guard so a malformed or
/// runaway value cannot produce an enormous row of icons on a phone.
const int maxSocialLinks = 12;

/// Parses the `/supabase/social-links` body into links, preserving the admin's order.
///
/// Pure, and forgiving by design: this feeds the bottom of the About screen, so a
/// malformed entry is SKIPPED rather than breaking the screen, and an odd body means
/// "no icons" - which is also the correct render when the admin configured none.
List<SocialLink> parseSocialLinks(Object? body) {
  if (body is! Map) return const [];
  final raw = body['links'];
  if (raw is! List) return const [];

  final out = <SocialLink>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final platform = item['platform']?.toString().trim() ?? '';
    final url = item['url']?.toString().trim() ?? '';
    // Only http(s) links: the icon opens an external application, and a `javascript:`
    // or `file:` URL there is exactly the kind of thing an admin form must never be
    // able to smuggle into a tap target.
    final isHttp = url.startsWith('https://') || url.startsWith('http://');
    if (platform.isEmpty || !isHttp) continue;
    out.add((platform: platform, url: url));
    if (out.length >= maxSocialLinks) break;
  }
  return out;
}

/// The admin-managed social icons for the About screen (owner's round-5 item 24).
///
/// Read through the app's own server, which reads the EXISTING `app_settings` table
/// (migration 028) - so this needs no new table and no migration. Empty on any
/// failure, which is indistinguishable from "none configured", and both are correct.
final aboutSocialLinksProvider = FutureProvider<List<SocialLink>>((ref) async {
  try {
    await SangeetMedia.ensurePortReady();
    final response = await globalDio.get(
      'http://127.0.0.1:${SangeetMedia.serverPort}/supabase/social-links',
      options: Options(
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    if (response.statusCode != 200) return const [];
    return parseSocialLinks(response.data);
  } catch (_) {
    return const [];
  }
});
