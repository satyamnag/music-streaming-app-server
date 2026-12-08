import 'package:flutter/material.dart' show ListTile;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/modules/auth/account_deletion.dart';
import 'package:sangeet/modules/settings/section_card_with_heading.dart';
import 'package:sangeet/provider/auth/clerk_auth_provider.dart';

/// Account section: the account-deletion entry point.
///
/// Owner's round-5 request (item 22) moved "Delete account" out of the Profile
/// screen and into Settings. Settings is the right home for it: it is where every
/// other irreversible preference already lives, it keeps the Profile screen about
/// identity and plan, and it is one level away from the tab bar rather than being
/// the most visually prominent thing on the listener's own page.
///
/// It is rendered for a signed-in listener only - a signed-out visitor has no
/// account to delete, and a button that cannot do anything would be a lie.
///
/// Google Play's account-deletion requirement is satisfied by this in-app path
/// plus the web page linked from the store listing; the dialog states plainly
/// that the action is permanent.
class SettingsAccountSection extends ConsumerWidget {
  const SettingsAccountSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(
      clerkAuthProvider.select((value) => value.value?.signedIn ?? false),
    );
    if (!signedIn) return const SizedBox.shrink();

    return SectionCardWithHeading(
      heading: 'Account',
      children: [
        ListTile(
          leading: const Icon(SangeetIcons.trash),
          title: const Text('Delete account'),
          subtitle: const Text('Permanently remove your account and all its data'),
          onTap: () => confirmAndDeleteAccount(context, ref),
        ),
      ],
    );
  }
}
