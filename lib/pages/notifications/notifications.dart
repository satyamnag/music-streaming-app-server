import 'package:auto_route/auto_route.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'package:sangeet/components/adaptive/adaptive_pop_sheet_list.dart';
import 'package:sangeet/components/button/back_button.dart';
import 'package:sangeet/components/titlebar/titlebar.dart';
import 'package:sangeet/modules/notifications/app_notification.dart';
import 'package:sangeet/modules/notifications/notification_actions.dart';
import 'package:sangeet/modules/notifications/notifications_store.dart';
import 'package:sangeet/services/app_deep_link_router.dart';

/// The dedicated notifications screen.
///
/// One newest-first feed of BOTH OneSignal surfaces the app records — push
/// notifications and in-app messages — with unread marking and a "mark all
/// read" action. Reached from the bell in the home header, which carries the
/// unseen count.
///
/// The list is local because the SDK offers no history API: see
/// [NotificationsStore] for why.
@RoutePage()
class NotificationsScreen extends HookConsumerWidget {
  const NotificationsScreen({super.key});

  static const name = "notifications";

  @override
  Widget build(BuildContext context, ref) {
    final theme = Theme.of(context);
    final store = ref.watch(notificationsStoreProvider);

    useEffect(() {
      store.ensureLoaded();
      return null;
    }, [store]);

    // SafeArea(bottom: false) wraps the Scaffold exactly as the other routed
    // pages do (see home_see_all.dart): without it the TitleBar — and with it the
    // back button — is laid out under the status bar and is invisible.
    return SafeArea(
      bottom: false,
      child: Scaffold(
        headers: const [
          TitleBar(
            leading: [BackButton()],
            title: Text('Notifications'),
          ),
        ],
        child: ValueListenableBuilder<List<AppNotification>>(
        valueListenable: store.items,
        builder: (context, entries, _) {
          final unread = entries.where((e) => !e.read).length;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (entries.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          unread == 0
                              ? 'You are all caught up'
                              : '$unread unseen',
                          style: theme.typography.small.copyWith(
                            color: theme.colorScheme.mutedForeground,
                          ),
                        ),
                      ),
                      Button.text(
                        onPressed: unread == 0 ? null : store.markAllRead,
                        child: const Text('Mark all read'),
                      ),
                      // Clear everything, behind a confirmation: it is the one
                      // destructive action on this screen.
                      Button.text(
                        onPressed: () => _confirmClearAll(context, store),
                        child: Text(
                          'Clear all',
                          style: TextStyle(color: theme.colorScheme.destructive),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: entries.isEmpty
                    ? _EmptyState(theme: theme)
                    : ListView.separated(
                        padding: const EdgeInsets.only(top: 4, bottom: 24),
                        itemCount: entries.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 1,
                          color: theme.colorScheme.border.withValues(alpha: .4),
                        ),
                        itemBuilder: (context, index) => _NotificationTile(
                          entry: entries[index],
                          theme: theme,
                          // Marks the row read AND follows the link it carried,
                          // through the same deep-link router the OneSignal
                          // click handler uses.
                          onTap: () => handleNotificationTap(
                            entries[index],
                            markRead: store.markRead,
                            openLink: AppDeepLinkRouter.instance.handle,
                          ),
                          // Seen/unseen are both reachable, and a row can be
                          // removed: the full set of inbox operations the owner
                          // asked for.
                          onToggleRead: () {
                            final entry = entries[index];
                            if (entry.read) {
                              store.markUnread(entry.id);
                            } else {
                              store.markRead(entry.id);
                            }
                          },
                          onDelete: () => store.remove(entries[index].id),
                        ),
                      ),
              ),
            ],
          );
          },
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.theme});

  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.notifications_none,
              size: 40,
              color: theme.colorScheme.mutedForeground,
            ),
            const Gap(12),
            Text(
              'No notifications yet',
              style: theme.typography.p.copyWith(
                color: theme.colorScheme.mutedForeground,
              ),
            ),
            const Gap(4),
            Text(
              'Push notifications and in-app messages from Soulful Bhakti Songs '
              'will appear here.',
              textAlign: TextAlign.center,
              style: theme.typography.small.copyWith(
                color: theme.colorScheme.mutedForeground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One inbox row: kind icon, headline, detail, relative age and an unread dot.
class _NotificationTile extends StatelessWidget {
  const _NotificationTile({
    required this.entry,
    required this.theme,
    required this.onTap,
    required this.onToggleRead,
    required this.onDelete,
  });

  final AppNotification entry;
  final ThemeData theme;
  final VoidCallback onTap;
  final VoidCallback onToggleRead;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final isPush = entry.kind == AppNotificationKind.push;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        color: entry.read ? null : theme.colorScheme.primary.withValues(alpha: .04),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                isPush
                    ? Icons.notifications_none
                    : Icons.chat_bubble_outline,
                size: 22,
                color: isPush
                    ? theme.colorScheme.primary
                    : theme.colorScheme.mutedForeground,
              ),
            ),
            const Gap(12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry.title,
                          // Three lines of headline. A one-line title (the usual case)
                          // looks identical to before - the extra room only matters for
                          // a long one, and the body below carries the full message.
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.typography.p.copyWith(
                            fontWeight:
                                entry.read ? FontWeight.w400 : FontWeight.w600,
                          ),
                        ),
                      ),
                      const Gap(8),
                      Text(
                        _relativeAge(entry.receivedAt),
                        style: theme.typography.xSmall.copyWith(
                          color: theme.colorScheme.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                  if (entry.body != null && entry.body!.trim().isNotEmpty) ...[
                    const Gap(2),
                    // THE FULL MESSAGE, never a preview (owner report, 2026-12-12:
                    // "full onesignal push notification is not showing"). The inbox
                    // clipped the body to three lines with an ellipsis, so a push written
                    // in the dashboard arrived intact and was then cut off on screen.
                    //
                    // No maxLines and no overflow: the row is a plain Container in a
                    // scrollable list with no height constraint, so it grows to whatever
                    // the message needs. The stored body was already complete - the
                    // truncation was only ever here.
                    Text(
                      entry.body!,
                      style: theme.typography.small.copyWith(
                        color: theme.colorScheme.mutedForeground,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (!entry.read) ...[
              const Gap(10),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            ],
            // Seen/unseen and remove, per row. The adaptive list is the app's own
            // pattern (a popup menu on wide screens, a sheet on a phone), so the
            // actions behave like every other overflow menu in the app.
            const Gap(2),
            AdaptivePopSheetList<_NotificationAction>(
              tooltip: 'Notification actions',
              offset: const Offset(-8, 8),
              icon: Icon(
                Icons.more_vert,
                size: 18,
                color: theme.colorScheme.mutedForeground,
              ),
              onSelected: (action) {
                if (action == _NotificationAction.delete) {
                  onDelete();
                } else {
                  onToggleRead();
                }
              },
              items: (context) => [
                AdaptiveMenuButton(
                  value: _NotificationAction.toggleRead,
                  leading: Icon(
                    entry.read
                        ? Icons.mark_email_unread_outlined
                        : Icons.done_all,
                    size: 18,
                  ),
                  child: Text(entry.read ? 'Mark as unseen' : 'Mark as seen'),
                ),
                AdaptiveMenuButton(
                  value: _NotificationAction.delete,
                  leading: Icon(
                    Icons.delete_outline,
                    size: 18,
                    color: theme.colorScheme.destructive,
                  ),
                  child: Text(
                    'Delete',
                    style: TextStyle(color: theme.colorScheme.destructive),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// What the per-row overflow menu can do.
enum _NotificationAction { toggleRead, delete }

/// Removes every notification, after a confirmation.
///
/// The confirmation is required because this is the only destructive action on
/// the screen and there is no undo; a mis-tap on "Clear all" sitting next to
/// "Mark all read" must not empty the inbox.
Future<void> _confirmClearAll(
  BuildContext context,
  NotificationsStore store,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Clear all notifications?'),
      content: const Text(
        'This removes every notification from this device. '
        'It cannot be undone.',
      ),
      actions: [
        Button.outline(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        Button.destructive(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Clear all'),
        ),
      ],
    ),
  );
  if (confirmed == true) {
    await store.clear();
  }
}

/// "now" / "5m" / "3h" / "2d", falling back to a date after a week.
String _relativeAge(DateTime at, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final diff = current.difference(at);
  if (diff.isNegative || diff.inMinutes < 1) return 'now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m';
  if (diff.inHours < 24) return '${diff.inHours}h';
  if (diff.inDays < 7) return '${diff.inDays}d';
  final d = at.toLocal();
  final month = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '$day/$month/${d.year}';
}
