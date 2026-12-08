// The OneSignal event → notifications-inbox mapping.
//
// This is the half of item 3 that can be proven without sending a real push:
// given the event fields OneSignal hands the app, what does the Notifications
// screen show? The mapping used to live inline in main.dart, where nothing could
// reach it; it is now pure and these tests pin its rules.
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/modules/notifications/app_notification.dart';

void main() {
  final at = DateTime(2026, 12, 7, 10, 30);

  group('a PUSH becomes an inbox entry', () {
    test('title, body and launch URL are carried through', () {
      final entry = AppNotification.fromPush(
        notificationId: 'os-123',
        title: '  Durga Puja special  ',
        body: 'Listen to the new album',
        launchUrl: 'sangeet://track/abc',
        deepLinkData: null,
        receivedAt: at,
      )!;

      expect(entry.id, 'os-123');
      expect(entry.kind, AppNotificationKind.push);
      expect(entry.title, 'Durga Puja special', reason: 'title is trimmed');
      expect(entry.body, 'Listen to the new album');
      expect(entry.deepLink, 'sangeet://track/abc');
      expect(entry.read, isFalse, reason: 'a new entry is unseen');
      expect(entry.receivedAt, at);
    });

    test('an empty title still yields a readable headline', () {
      final entry = AppNotification.fromPush(
        notificationId: 'os-2',
        title: '   ',
        body: null,
        launchUrl: null,
        deepLinkData: null,
        receivedAt: at,
      )!;
      expect(entry.title, 'Soulful Bhakti Songs');
    });

    test('the dashboard deeplink is used when the push has no launch URL', () {
      final entry = AppNotification.fromPush(
        notificationId: 'os-3',
        title: 'T',
        body: null,
        launchUrl: null,
        deepLinkData: 'sangeet://album/x',
        receivedAt: at,
      )!;
      expect(entry.deepLink, 'sangeet://album/x');
    });

    test('a launch URL wins over the deeplink key', () {
      final entry = AppNotification.fromPush(
        notificationId: 'os-4',
        title: 'T',
        body: null,
        launchUrl: 'sangeet://track/one',
        deepLinkData: 'sangeet://track/two',
        receivedAt: at,
      )!;
      expect(entry.deepLink, 'sangeet://track/one');
    });

    test('a blank link is stored as null, never as an empty string', () {
      final entry = AppNotification.fromPush(
        notificationId: 'os-5',
        title: 'T',
        body: null,
        launchUrl: '   ',
        deepLinkData: '  ',
        receivedAt: at,
      )!;
      expect(entry.deepLink, isNull);
    });

    test('a push with no id is refused, because it cannot be de-duplicated', () {
      expect(
        AppNotification.fromPush(
          notificationId: '  ',
          title: 'T',
          body: null,
          launchUrl: null,
          deepLinkData: null,
          receivedAt: at,
        ),
        isNull,
      );
      expect(
        AppNotification.fromPush(
          notificationId: null,
          title: 'T',
          body: null,
          launchUrl: null,
          deepLinkData: null,
          receivedAt: at,
        ),
        isNull,
      );
    });
  });

  group('an IN-APP MESSAGE becomes an inbox entry', () {
    test('it is recorded with a generic title and its own kind', () {
      final entry = AppNotification.fromInAppMessage(
        messageId: 'msg-1',
        receivedAt: at,
      )!;
      expect(entry.kind, AppNotificationKind.inApp);
      expect(entry.title, 'In-app message');
      expect(entry.id, startsWith('iam-msg-1-'));
      expect(entry.read, isFalse);
    });

    test('the same message shown twice is two rows', () {
      final first = AppNotification.fromInAppMessage(
        messageId: 'msg-1',
        receivedAt: at,
      )!;
      final second = AppNotification.fromInAppMessage(
        messageId: 'msg-1',
        receivedAt: at.add(const Duration(minutes: 5)),
      )!;
      expect(first.id, isNot(second.id),
          reason: 'a message may legitimately be shown again; each display is '
              'its own entry');
    });

    test('a message with no id is refused', () {
      expect(
        AppNotification.fromInAppMessage(messageId: '', receivedAt: at),
        isNull,
      );
      expect(
        AppNotification.fromInAppMessage(messageId: null, receivedAt: at),
        isNull,
      );
    });
  });

  test('a recorded entry round-trips through JSON (persisted inbox)', () {
    final entry = AppNotification.fromPush(
      notificationId: 'os-9',
      title: 'T',
      body: 'B',
      launchUrl: 'sangeet://track/z',
      deepLinkData: null,
      receivedAt: at,
    )!;
    final restored = AppNotification.fromJson(entry.toJson())!;
    expect(restored.id, entry.id);
    expect(restored.kind, entry.kind);
    expect(restored.title, entry.title);
    expect(restored.body, entry.body);
    expect(restored.deepLink, entry.deepLink);
    expect(restored.receivedAt, entry.receivedAt);
  });
}
