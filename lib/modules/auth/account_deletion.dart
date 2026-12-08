import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'package:sangeet/provider/auth/clerk_auth_provider.dart';

/// Confirms and performs account deletion.
///
/// Extracted so the ONE destructive action in the app has exactly one
/// implementation. It used to live inline in the Profile screen; the owner asked
/// for it to move to Settings (round 5, item 22), and copying the confirm dialog
/// and the error handling into a second place would have let the two drift - the
/// failure paths here (dialog dismissed, provider error, unmount mid-await) are
/// exactly the kind that rot when duplicated.
///
/// Returns true when the account was deleted, false when the listener cancelled
/// or the deletion failed (in which case the failure has already been shown).
Future<bool> confirmAndDeleteAccount(
  BuildContext context,
  WidgetRef ref,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Delete account?'),
      content: const Text(
        'This will permanently delete your Soulful Bhakti Songs account and all '
        'data associated with it. This action cannot be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        Button.destructive(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );

  // Cancelled, or the screen went away while the dialog was open.
  if (confirmed != true || !context.mounted) return false;

  final failure = await ref.read(clerkAuthProvider.notifier).deleteAccount();

  // The screen may have been popped by the sign-out that deletion triggers.
  if (!context.mounted) return false;

  if (failure != null) {
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Something went wrong'),
        content: Text(failure),
        actions: [
          Button.primary(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    return false;
  }

  ref.invalidate(clerkAuthProvider);
  return true;
}
