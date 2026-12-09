/// One entry in the in-app notification inbox.
///
/// The inbox exists because neither OneSignal nor its Flutter SDK exposes a
/// "notification history" or an "unread count": the SDK hands the app an event
/// when a push arrives in the foreground or is tapped, and a message id when an
/// in-app message is shown. Anything the user can browse later therefore has to
/// be recorded by the app itself, which is what this model stores.
///
/// [kind] separates the two OneSignal surfaces the screen shows together:
///   * [AppNotificationKind.push]  — a push notification (title/body/link).
///   * [AppNotificationKind.inApp] — an in-app message. The SDK's
///     `OSInAppMessage` carries ONLY `messageId` (verified against
///     onesignal_flutter 5.5.2 `src/inappmessage.dart`), so an in-app entry has a
///     generic title and no body: the message's own copy lives inside the message
///     the listener just saw, and inventing text for it would be a lie. A click
///     URL from the message is recorded as the entry's [deepLink].
library;

/// Which OneSignal surface produced an entry.
enum AppNotificationKind {
  /// A push notification.
  push,

  /// A OneSignal in-app message.
  inApp,
}

/// A single inbox entry, persisted as JSON.
class AppNotification {
  const AppNotification({
    required this.id,
    required this.kind,
    required this.title,
    this.body,
    this.deepLink,
    required this.receivedAt,
    this.read = false,
  });

  /// Stable identifier used to de-duplicate. For a push this is the OneSignal
  /// notification id; for an in-app message it is the message id (plus a
  /// timestamp, because the same message may legitimately be shown again).
  final String id;

  final AppNotificationKind kind;

  /// Headline shown in the list.
  final String title;

  /// Optional detail line.
  final String? body;

  /// Link the entry points at, when the payload carried one.
  final String? deepLink;

  /// When the app recorded it. Used for newest-first ordering.
  final DateTime receivedAt;

  /// Whether the user has seen it.
  final bool read;

  AppNotification copyWith({bool? read}) {
    return AppNotification(
      id: id,
      kind: kind,
      title: title,
      body: body,
      deepLink: deepLink,
      receivedAt: receivedAt,
      read: read ?? this.read,
    );
  }

  /// Builds the inbox entry for a OneSignal PUSH.
  ///
  /// Pure on purpose: the mapping from the SDK's event to what the Notifications
  /// screen shows used to live inline in `main.dart`, where no test could reach
  /// it. Keeping it here means the rules below are unit-tested:
  ///
  ///  * a push with no title still gets a usable headline rather than a blank
  ///    row (the app's own name);
  ///  * the link prefers the push's own launch URL, then the `deeplink` key set
  ///    under Additional Data in the dashboard, and is null when neither has a
  ///    value - never an empty string;
  ///  * a push with no id cannot be de-duplicated, so it is refused rather than
  ///    stored as a row that would duplicate on every arrival.
  ///
  /// Returns null when there is nothing stable to store.
  static AppNotification? fromPush({
    required String? notificationId,
    required String? title,
    required String? body,
    required String? launchUrl,
    required Object? deepLinkData,
    required DateTime receivedAt,
    String fallbackTitle = 'Soulful Bhakti Songs',
  }) {
    final id = (notificationId ?? '').trim();
    if (id.isEmpty) return null;

    final trimmedTitle = (title ?? '').trim();
    final fromData = deepLinkData is String ? deepLinkData.trim() : '';
    final link = (launchUrl ?? '').trim().isNotEmpty
        ? launchUrl!.trim()
        : (fromData.isNotEmpty ? fromData : null);

    return AppNotification(
      id: id,
      kind: AppNotificationKind.push,
      title: trimmedTitle.isEmpty ? fallbackTitle : trimmedTitle,
      body: body,
      deepLink: link,
      receivedAt: receivedAt,
    );
  }

  /// Builds the inbox entry for a OneSignal IN-APP MESSAGE.
  ///
  /// The SDK's `OSInAppMessage` exposes only its id, so the title is generic by
  /// necessity. The id is suffixed with the display time on purpose: the same
  /// message may legitimately be shown again, and each display is its own row
  /// instead of silently collapsing into the first.
  static AppNotification? fromInAppMessage({
    required String? messageId,
    required DateTime receivedAt,
    String title = 'In-app message',
  }) {
    final id = (messageId ?? '').trim();
    if (id.isEmpty) return null;
    return AppNotification(
      id: 'iam-$id-${receivedAt.millisecondsSinceEpoch}',
      kind: AppNotificationKind.inApp,
      title: title,
      receivedAt: receivedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'kind': kind.name,
      'title': title,
      if (body != null) 'body': body,
      if (deepLink != null) 'deepLink': deepLink,
      'receivedAt': receivedAt.toIso8601String(),
      'read': read,
    };
  }

  /// Returns null for a malformed entry rather than throwing, so one corrupt
  /// row cannot lose the whole inbox.
  static AppNotification? fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final title = json['title'];
    final receivedAt = DateTime.tryParse('${json['receivedAt']}');
    if (id is! String || id.isEmpty || title is! String || receivedAt == null) {
      return null;
    }
    final kindName = json['kind'];
    return AppNotification(
      id: id,
      kind: AppNotificationKind.values.firstWhere(
        (k) => k.name == kindName,
        orElse: () => AppNotificationKind.push,
      ),
      title: title,
      body: json['body'] is String ? json['body'] as String : null,
      deepLink: json['deepLink'] is String ? json['deepLink'] as String : null,
      receivedAt: receivedAt,
      read: json['read'] == true,
    );
  }
}
