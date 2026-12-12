// The inbox must show the WHOLE push message (owner report, 2026-12-12: "full onesignal
// push notification is not showing on notification screen").
//
// The body was always stored in full - AppNotification.fromPush copies it verbatim - so
// the truncation was purely the tile: `maxLines: 3` plus an ellipsis. These tests pin both
// halves: the data is complete, and the tile no longer clips it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/modules/notifications/app_notification.dart';

const _longBody =
    'May your heart be filled with devotion, peace, and divine blessings. '
    'Welcome to Soulful Bhakti, your sacred destination for bhakti songs, '
    'lyrics and daily darshan. This sentence exists only to make the message '
    'much longer than three lines so the tile is forced to grow.';

void main() {
  group('the stored body is the full message', () {
    test('nothing is trimmed away when a push is recorded', () {
      final entry = AppNotification.fromPush(
        notificationId: 'push-1',
        title: 'Welcome to Soulful Bhakti',
        body: _longBody,
        launchUrl: null,
        deepLinkData: null,
        receivedAt: DateTime(2026, 12, 12),
      );

      expect(entry, isNotNull);
      expect(entry!.body, _longBody);
      expect(entry.body!.length, _longBody.length);
      expect(entry.body!.endsWith('grow.'), isTrue);
    });

    test('a body with newlines survives intact', () {
      const body = 'Line one.\nLine two.\n\nLine four.';
      final entry = AppNotification.fromPush(
        notificationId: 'push-2',
        title: 'Two lines',
        body: body,
        launchUrl: null,
        deepLinkData: null,
        receivedAt: DateTime(2026, 12, 12),
      );
      expect(entry!.body, body);
    });
  });

  group('the tile shows the whole body', () {
    final page =
        File('lib/pages/notifications/notifications.dart').readAsStringSync();

    test('the body text has no line limit', () {
      // The body is the only Text whose style uses the small type + muted colour.
      final use = page.indexOf('entry.body!');
      expect(use, greaterThan(0));
      // The Text that renders the body, and nothing beyond it.
      final region = page.substring(use, use + 260);
      expect(region.contains('entry.body!'), isTrue);
      expect(region.contains('maxLines'), isFalse,
          reason: 'any maxLines here truncates the message again');
      expect(region.contains('TextOverflow.ellipsis'), isFalse,
          reason: 'the inbox must never ellipsise the body');
    });

    test('the headline still has a limit, so a rogue title cannot explode a row', () {
      expect(page.contains('maxLines: 3'), isTrue);
    });

    test('nothing else in the notifications page clips text', () {
      // One limit remains (the headline). A second one means a body or preview was
      // clipped somewhere else on the screen.
      final limits = RegExp(r'maxLines:').allMatches(page).length;
      expect(limits, 1);
    });
  });
}
