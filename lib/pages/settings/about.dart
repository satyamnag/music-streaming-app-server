import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:sangeet/collections/assets.gen.dart';
import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/components/button/back_button.dart';
import 'package:sangeet/components/titlebar/titlebar.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/provider/about/social_links.dart';
import 'package:url_launcher/url_launcher_string.dart';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:auto_route/auto_route.dart';

@RoutePage()
class AboutSangeetPage extends HookConsumerWidget {
  static const name = "about";

  const AboutSangeetPage({super.key});

  @override
  Widget build(BuildContext context, ref) {
    // Show the installed app version as "buildNumber (version)", e.g. "71 (1.0.0)",
    // so the About screen always reflects the actual running build.
    final packageInfo = useFuture(PackageInfo.fromPlatform());
    final versionLabel = packageInfo.data == null
        ? ""
        : "${packageInfo.data!.buildNumber} (${packageInfo.data!.version})";
    return SafeArea(
      bottom: false,
      child: Scaffold(
        headers: [
          TitleBar(
            leading: const [BackButton()],
            title: Text(context.l10n.about_spotube),
          )
        ],
        child: SingleChildScrollView(
          padding: EdgeInsets.only(bottom: 40 + context.bottomPlayerReserve),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: Column(
              children: [
                const SizedBox(height: 24),
                Center(
                  // The full lockup, UNCLIPPED.
                  //
                  // This was a `ClipOval`, which suited the previous round emblem
                  // but crops the wordmark of the current master (monogram + flame
                  // + "Soulful Bhakti Songs / Songs") at all four corners. The asset now
                  // carries a transparent canvas, so it sits directly on the page
                  // surface and needs no clip at all.
                  child: Assets.branding.sangeetLogoPng.image(
                    height: 200,
                    width: 200,
                    fit: BoxFit.contain,
                  ),
                ),
                const SizedBox(height: 8),
                if (versionLabel.isNotEmpty)
                  Center(
                    child: Text(
                      versionLabel,
                      style: Theme.of(context).typography.xSmall.copyWith(
                          color: Theme.of(context).colorScheme.mutedForeground),
                    ),
                  ),
                const SizedBox(height: 20),
                Center(
                  child: Text(
                    "Welcome to Soulful Bhakti Songs - a new era of devotional music.\n\n"
                    "We blend the serenity of traditional ragas with modern "
                    "instrumentation to create soulful devotional songs that "
                    "bring peace, devotion and spiritual comfort.\n\n"
                    "Created for listeners of all ages, from children to elders, "
                    "our music is ideal for morning prayers, meditation, quiet "
                    "reflection or as a peaceful companion throughout the day.\n\n"
                    "Experience gentle, meaningful visuals that reflect the "
                    "divine presence in everyday life.",
                    textAlign: TextAlign.justify,
                  ).semiBold().large(),
                ),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    "Copyright & Rights Notice",
                    style: Theme.of(context).typography.h3,
                  ).bold(),
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    "All rights, title, and interest in and to all tracks released "
                    "by Soulful Bhakti Songs are owned and/or controlled by Soulful Bhakti Songs, "
                    "to the extent applicable. Unauthorized copying, reproduction, "
                    "duplication, distribution, modification, or other use of any "
                    "track, in whole or in part, is strictly prohibited without prior "
                    "written authorization from the applicable rights holder.\n\n"
                    "Soulful Bhakti Songs is operated by FAMERELAY PRIVATE LIMITED.",
                    textAlign: TextAlign.justify,
                  ),
                ),
                const SizedBox(height: 16),
                // Both policies, side by side (owner's round-5 request: they must
                // be HORIZONTAL, not one above the other). A `Wrap` was used here
                // and it stacked them vertically whenever the two buttons did not
                // fit on one line - which is every phone. A Row of two Expanded
                // buttons keeps them on one line at any width: each takes half the
                // space and the label ellipsises rather than the layout breaking.
                Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: Button(
                        style: const ButtonStyle.outline(),
                        leading: const Icon(SangeetIcons.connect),
                        onPressed: () {
                          launchUrlString(
                            "https://www.soulfulbhakti.com/privacy",
                            mode: LaunchMode.externalApplication,
                          );
                        },
                        child: const Text(
                          "Privacy Policy",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Button(
                        style: const ButtonStyle.outline(),
                        leading: const Icon(SangeetIcons.clipboard),
                        onPressed: () {
                          launchUrlString(
                            "https://www.soulfulbhakti.com/terms",
                            mode: LaunchMode.externalApplication,
                          );
                        },
                        child: const Text(
                          "Terms & Conditions",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
                // Social icons, exactly as many as the admin configured (item 24).
                // Renders nothing when none are set, so the screen looks as it always
                // did until the first link is added in the admin panel.
                const SizedBox(height: 20),
                const AboutSocialLinks(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The row of social icons at the bottom of the About screen.
///
/// Owner's round-5 item 24: the admin manages the icons and links; the app shows
/// exactly what is configured - five links means five icons. Nothing is hard-coded,
/// so adding or removing a link in the panel changes this row with no app release.
///
/// The links come from the app's own server reading the EXISTING `app_settings`
/// key/value table, so this needed no new table and no migration. Only http(s) URLs
/// survive the parse, because tapping an icon opens an external application.
class AboutSocialLinks extends HookConsumerWidget {
  const AboutSocialLinks({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final links = ref.watch(aboutSocialLinksProvider).asData?.value ?? const [];
    if (links.isEmpty) return const SizedBox.shrink();

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final link in links)
          Tooltip(
            tooltip:
                TooltipContainer(child: Text(_labelForPlatform(link.platform)))
                    .call,
            child: IconButton.ghost(
              onPressed: () {
                launchUrlString(
                  link.url,
                  mode: LaunchMode.externalApplication,
                );
              },
              icon: Icon(iconForPlatform(link.platform)),
            ),
          ),
      ],
    );
  }

  /// A human label for the tooltip / accessibility name.
  static String _labelForPlatform(String platform) {
    final name = platform.trim();
    if (name.isEmpty) return 'Social link';
    return name[0].toUpperCase() + name.substring(1);
  }
}

/// The icon for a configured platform slug.
///
/// Deliberately a small, explicit map with a safe fallback: an unknown platform (one
/// the admin types tomorrow) still gets a tappable, labelled icon rather than nothing,
/// and no icon here depends on a package-specific glyph that might not exist.
IconData iconForPlatform(String platform) {
  switch (platform.trim().toLowerCase()) {
    case 'youtube':
      return Icons.play_circle_fill;
    case 'instagram':
      return Icons.camera_alt;
    case 'facebook':
      return Icons.facebook;
    case 'telegram':
      return Icons.send;
    case 'whatsapp':
      return Icons.chat;
    case 'x':
    case 'twitter':
      return Icons.alternate_email;
    case 'email':
    case 'mail':
      return Icons.email;
    case 'website':
    case 'web':
      return Icons.public;
    case 'spotify':
    case 'music':
      return Icons.music_note;
    default:
      return Icons.link;
  }
}
