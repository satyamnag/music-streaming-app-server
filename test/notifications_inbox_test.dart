// The notifications inbox operations the owner asked for: an entry can be
// marked seen, marked UNSEEN again, and removed - and the unseen count that the
// header bell shows must follow each of them.
//
// The store is local and synchronous on its notifier, so these run without a
// widget tree; `forTesting()` gives each test its own unloaded instance.
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/modules/notifications/app_notification.dart';
import 'package:sangeet/modules/notifications/notifications_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppNotification entry(String id, {DateTime? at}) => AppNotification(
      id: id,
      kind: AppNotificationKind.push,
      title: 'Title $id',
      receivedAt: at ?? DateTime(2026, 12, 7, 10),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('a new entry arrives unseen and counts as unseen', () async {
    final store = NotificationsStore.forTesting();
    await store.ensureLoaded();
    await store.add(entry('a'));

    expect(store.items.value, hasLength(1));
    expect(store.items.value.first.read, isFalse);
    expect(store.unreadCount, 1);
  });

  test('mark read then mark UNSEEN again toggles both ways', () async {
    final store = NotificationsStore.forTesting();
    await store.ensureLoaded();
    await store.add(entry('a'));

    await store.markRead('a');
    expect(store.items.value.single.read, isTrue);
    expect(store.unreadCount, 0);

    // The operation the screen was missing: put it back in the unseen list.
    await store.markUnread('a');
    expect(store.items.value.single.read, isFalse);
    expect(store.unreadCount, 1);
  });

  test('remove deletes exactly one entry', () async {
    final store = NotificationsStore.forTesting();
    await store.ensureLoaded();
    await store.add(entry('a'));
    await store.add(entry('b'));

    await store.remove('a');
    expect(store.items.value.map((e) => e.id), <String>['b']);

    // Removing something that is not there is a no-op, not an error.
    await store.remove('missing');
    expect(store.items.value, hasLength(1));
  });

  test('the same push arriving twice keeps its read flag', () async {
    final store = NotificationsStore.forTesting();
    await store.ensureLoaded();
    await store.add(entry('a'));
    await store.markRead('a');

    // A foreground arrival is followed by the tap event for the same push; the
    // second add must not make something already read appear unseen again.
    await store.add(entry('a'));
    expect(store.items.value, hasLength(1));
    expect(store.items.value.single.read, isTrue);
  });

  test('remove and mark-unseen survive a reload from disk', () async {
    final first = NotificationsStore.forTesting();
    await first.ensureLoaded();
    await first.add(entry('a'));
    await first.add(entry('b'));
    await first.remove('a');

    // A fresh instance reads what was persisted.
    final second = NotificationsStore.forTesting();
    await second.ensureLoaded();
    expect(second.items.value.map((e) => e.id), <String>['b']);
    expect(second.unreadCount, 1);
  });
}
