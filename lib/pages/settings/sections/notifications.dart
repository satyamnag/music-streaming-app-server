import 'package:flutter/material.dart' show ListTile;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' hide ButtonStyle;
import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/modules/settings/section_card_with_heading.dart';
import 'package:sangeet/services/onesignal_service.dart';

/// Notifications section: the push-notification switch, moved here from the
/// Profile screen.
///
/// ## Why it lives in Settings
/// It is a preference about the app, like the analytics switch directly below
/// it, and Profile is about the listener's account. Keeping it on Profile also
/// meant two screens owned the same permission state.
///
/// ## What it does NOT change
/// The behaviour is the one the Profile row already had: the switch reports the
/// REAL Android permission, turning it on asks for permission (the only prompt
/// in the app is [OneSignalService.requestPermission]), and turning it off
/// opens this app's system notification settings, because Android offers no API
/// to revoke a notification permission from inside an app. Pretending to switch
/// something off when the OS still allows it would be a lie on a live screen.
///
/// The value is seeded from the service and follows it through
/// [OneSignalService.addPermissionObserver], so a grant made in the system
/// screen while this page is open is reflected when the listener comes back.
class SettingsNotificationsSection extends HookConsumerWidget {
  const SettingsNotificationsSection({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final enabled = useState(OneSignalService.instance.hasPushPermission);

    useEffect(() {
      void observer(bool granted) => enabled.value = granted;
      OneSignalService.instance.addPermissionObserver(observer);
      return () {
        OneSignalService.instance.removePermissionObserver(observer);
      };
    }, []);

    /// Turning ON asks for permission; turning OFF explains where the OS keeps
    /// the control and opens it. Never throws: a failed request simply leaves
    /// the switch reporting the unchanged permission.
    Future<void> setEnabled(bool value) async {
      if (value) {
        final granted = await OneSignalService.instance
            .requestPermission(fallbackToSettings: true);
        if (!context.mounted) return;
        enabled.value = granted;
        return;
      }
      await openAppSettings();
      if (!context.mounted) return;
      enabled.value = OneSignalService.instance.hasPushPermission;
      _showManagedElsewhereNotice(context);
    }

    return SectionCardWithHeading(
      // A literal, like the rest of this app's own copy: the generated
      // localizations carry no `notifications` key (the Profile screen's own row
      // used the literal string too), and adding one to the ARB files would
      // re-generate ~30 translated classes for a single English heading.
      heading: 'Notifications',
      children: [
        ListTile(
          leading: const Icon(SangeetIcons.ringtone),
          title: const Text('New bhajans and releases'),
          subtitle: const Text(
            'Get a notification when a new bhajan or release is published',
          ),
          trailing: Switch(
            value: enabled.value,
            onChanged: setEnabled,
          ),
          onTap: () => setEnabled(!enabled.value),
        ),
      ],
    );
  }

  /// Explains why the switch cannot be turned off here, so the row never looks
  /// broken. Same message the Profile row showed.
  void _showManagedElsewhereNotice(BuildContext context) {
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Notifications are managed by Android'),
        content: const Text(
          'Turn Soulful Bhakti Songs notifications off in the notification settings '
          'this screen just opened.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}
