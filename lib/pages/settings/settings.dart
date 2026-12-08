import 'package:flutter/material.dart' show Material, MaterialType;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shadcn_flutter/shadcn_flutter_extension.dart';
import 'package:sangeet/components/titlebar/titlebar.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/pages/settings/sections/about.dart';
import 'package:sangeet/pages/settings/sections/account.dart';
import 'package:sangeet/pages/settings/sections/appearance.dart';
import 'package:sangeet/pages/settings/sections/content_language.dart';
import 'package:sangeet/pages/settings/sections/desktop.dart';
import 'package:sangeet/pages/settings/sections/language_region.dart';
import 'package:sangeet/pages/settings/sections/notifications.dart';
import 'package:sangeet/pages/settings/sections/playback.dart';
import 'package:sangeet/pages/settings/sections/privacy.dart';
import 'package:sangeet/provider/user_preferences/user_preferences_provider.dart';
import 'package:sangeet/utils/platform.dart';
import 'package:auto_route/auto_route.dart';

@RoutePage()
class SettingsPage extends HookConsumerWidget {
  static const name = "settings";

  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final controller = useScrollController();
    final preferencesNotifier = ref.watch(userPreferencesProvider.notifier);

    Future<void> confirmReset() async {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.restore_defaults),
          content: Text(context.l10n.restore_defaults_confirmation),
          actions: [
            Button.outline(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(context.l10n.decline),
            ),
            Button.destructive(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(context.l10n.accept),
            ),
          ],
        ),
      );
      if (accepted == true) {
        await preferencesNotifier.reset();
      }
    }

    return SafeArea(
      bottom: false,
      child: Scaffold(
        headers: const [TitleBar()],
        child: Scrollbar(
          controller: controller,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: ScrollConfiguration(
                behavior: const ScrollBehavior().copyWith(scrollbars: false),
                child: Material(
                  type: MaterialType.transparency,
                  child: ListView(
                    controller: controller,
                    padding: EdgeInsets.fromLTRB(
                      16,
                      16,
                      16,
                      context.bottomPlayerReserve,
                    ),
                    children: [
                      Center(
                        child: Text(
                          context.l10n.settings,
                          textAlign: TextAlign.center,
                          style: context.theme.typography.h3.copyWith(
                            color: context.theme.colorScheme.foreground,
                          ),
                        ),
                      ),
                      const Gap(4),
                      Center(
                        child: Text(
                          context.l10n.settings_subtitle,
                          textAlign: TextAlign.center,
                          style: context.theme.typography.small.copyWith(
                            color: context.theme.colorScheme.mutedForeground,
                          ),
                        ),
                      ),
                      const Gap(16),
                      const SettingsLanguageRegionSection(),
                      const Gap(12),
                      // Which BHAJANS are shown. Separate from the section above,
                      // which sets the app's own language.
                      const SettingsContentLanguageSection(),
                      const Gap(12),
                      const SettingsAppearanceSection(),
                      const Gap(12),
                      // Notifications sits with the other app-level preferences,
                      // above playback and privacy: it is a preference about what
                      // the app may send, not about the listener's account (which
                      // is why it moved here from the Profile screen).
                      const SettingsNotificationsSection(),
                      const Gap(12),
                      const SettingsPlaybackSection(),
                      const Gap(12),
                      const SettingsPrivacySection(),
                      const Gap(12),
                      // Account actions (Delete account) live here rather than on
                      // the Profile screen - round 5, item 22. Next to the privacy
                      // controls because both concern the listener's data, and the
                      // section renders only for a signed-in listener.
                      const SettingsAccountSection(),
                      if (kIsDesktop) ...[
                        const Gap(12),
                        const SettingsDesktopSection(),
                      ],
                      const Gap(12),
                      const SettingsAboutSection(),
                      const Gap(12),
                      Center(
                        child: Button.destructive(
                          onPressed: confirmReset,
                          child: Text(context.l10n.restore_defaults),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
