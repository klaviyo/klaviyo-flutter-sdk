import 'inbox_action.dart';
import 'inbox_bridge_parsing.dart';

/// The kind of content an inbox message carries.
///
/// New values may be added in minor releases, so a `switch` over this enum
/// should always handle the default case.
enum InboxMessageType {
  /// A delivered push notification.
  push,

  /// A type this version of the SDK has no case for. The message's
  /// [UnknownContent] keeps the raw type string and its JSON.
  unknown;

  /// The value the native bridge expects for this type: the lowercase name,
  /// which is also the `type` a message's content map carries.
  String get wireValue => name;
}

/// What an inbox message carries beyond its envelope.
///
/// New subclasses may be added in minor releases, so a `switch` over this type
/// should always handle the default case.
sealed class InboxContent {
  const InboxContent();

  /// The kind of content.
  InboxMessageType get type;

  /// Create content from its bridge map, choosing the shape by `type`.
  ///
  /// Throws an [ArgumentError] when `type` is missing or is not one of the
  /// shapes this version knows, or when a field the shape requires is missing.
  factory InboxContent.fromMap(Map<String, dynamic> map) {
    switch (map['type']) {
      case 'push':
        return PushContent.fromMap(map);
      case 'unknown':
        return UnknownContent.fromMap(map);
      default:
        throw ArgumentError(
          "Unrecognized content type '${map['type']}' in inbox message",
        );
    }
  }

  /// Convert to the bridge map shape.
  Map<String, dynamic> toMap();
}

/// The content of a delivered push.
final class PushContent extends InboxContent {
  /// The full title, for a detail view. [InboxMessage.title] is the list
  /// row's and may be a preview.
  final String? title;

  /// The full body, for a detail view. [InboxMessage.body] is the list row's
  /// and may be a preview.
  final String? body;

  /// The media the push carried, when it had any.
  ///
  /// The host downloads and caches the media; only the URL is stored.
  final InboxMedia? media;

  /// The message's action buttons, in the order the push configured them.
  final List<InboxAction> actions;

  /// The push's custom key/value data, as strings. Empty when it had none.
  final Map<String, String> customData;

  /// The badge instructions the push carried, or null when it carried none.
  ///
  /// This is not the inbox's unread count: use
  /// [KlaviyoSDK.fetchInboxUnreadCount] for that.
  final InboxBadge? badge;

  /// When this device captured the push.
  ///
  /// UTC: the native SDKs report epoch milliseconds, which denote an instant.
  /// Call [DateTime.toLocal] to render it in the device's time zone.
  final DateTime receivedAt;

  /// Creates the content of a push message.
  const PushContent({
    this.title,
    this.body,
    this.media,
    this.actions = const [],
    this.customData = const {},
    this.badge,
    required this.receivedAt,
  });

  @override
  InboxMessageType get type => InboxMessageType.push;

  /// Create push content from its bridge map.
  ///
  /// [receivedAt] is required, because native always populates it. Optional
  /// fields tolerate absence.
  factory PushContent.fromMap(Map<String, dynamic> map) {
    final receivedAt = epochMillisToUtc(map['receivedAt']);
    if (receivedAt == null) {
      throw ArgumentError(
        "Missing or invalid required field 'receivedAt' in inbox push content",
      );
    }
    final media = map['media'];
    final badge = map['badge'];
    return PushContent(
      title: map['title'] as String?,
      body: map['body'] as String?,
      media: media is Map
          ? InboxMedia.fromMap(Map<String, dynamic>.from(media))
          : null,
      actions: actionListFromBridge(map['actions']),
      customData: stringMapFromBridge(map['customData']),
      badge: badge is Map
          ? InboxBadge.fromMap(Map<String, dynamic>.from(badge))
          : null,
      receivedAt: receivedAt,
    );
  }

  @override
  Map<String, dynamic> toMap() => {
        'type': 'push',
        'title': title,
        'body': body,
        'media': media?.toMap(),
        'actions': actions.map((action) => action.toMap()).toList(),
        'customData': customData,
        'badge': badge?.toMap(),
        'receivedAt': receivedAt.millisecondsSinceEpoch,
      };

  @override
  String toString() => 'PushContent(title: $title, body: $body, '
      'actions: ${actions.length}, customData: ${customData.length})';

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! PushContent) return false;
    if (other.title != title ||
        other.body != body ||
        other.media != media ||
        other.badge != badge ||
        other.receivedAt != receivedAt ||
        other.customData.length != customData.length ||
        other.actions.length != actions.length) {
      return false;
    }
    for (final entry in customData.entries) {
      if (other.customData[entry.key] != entry.value) return false;
    }
    for (var i = 0; i < actions.length; i++) {
      if (other.actions[i] != actions[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        title,
        body,
        media,
        badge,
        receivedAt,
        // MapEntry has identity equality, so hash each key/value pair explicitly
        // rather than the entries themselves.
        Object.hashAllUnordered(
          customData.entries
              .map((entry) => Object.hash(entry.key, entry.value)),
        ),
        Object.hashAll(actions),
      );
}

/// Content of a type this version of the SDK has no case for.
///
/// The raw type string and its JSON are kept verbatim, so a host can still
/// show or forward the message.
final class UnknownContent extends InboxContent {
  /// The type string exactly as the message carried it.
  final String rawType;

  /// The content's JSON, verbatim.
  final String json;

  /// Creates content of a type this version doesn't know.
  const UnknownContent({required this.rawType, required this.json});

  @override
  InboxMessageType get type => InboxMessageType.unknown;

  /// Create unknown content from its bridge map.
  ///
  /// Throws an [ArgumentError] when [rawType] or [json] is missing.
  factory UnknownContent.fromMap(Map<String, dynamic> map) {
    final rawType = map['rawType'];
    final json = map['json'];
    if (rawType is! String || rawType.isEmpty) {
      throw ArgumentError(
        "Missing required field 'rawType' in inbox unknown content",
      );
    }
    if (json is! String) {
      throw ArgumentError(
        "Missing required field 'json' in inbox unknown content",
      );
    }
    return UnknownContent(rawType: rawType, json: json);
  }

  @override
  Map<String, dynamic> toMap() =>
      {'type': 'unknown', 'rawType': rawType, 'json': json};

  @override
  String toString() => 'UnknownContent(rawType: $rawType)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UnknownContent && other.rawType == rawType && other.json == json;

  @override
  int get hashCode => Object.hash(rawType, json);
}

/// The media a push carried.
final class InboxMedia {
  /// The media URL.
  final String url;

  /// The media's type as the push sent it (`rich-media-type`), or null when it
  /// sent none. Not normalized: it may be an extension such as `png` or a MIME
  /// type such as `image/png`.
  final String? type;

  /// Creates media at [url] with an optional [type].
  const InboxMedia({required this.url, this.type});

  /// Create media from its bridge map. Throws an [ArgumentError] when the URL
  /// is missing.
  factory InboxMedia.fromMap(Map<String, dynamic> map) {
    final url = map['url'];
    if (url is! String || url.isEmpty) {
      throw ArgumentError("Missing required field 'url' in inbox media");
    }
    return InboxMedia(url: url, type: map['type'] as String?);
  }

  /// Convert to the bridge map shape.
  Map<String, dynamic> toMap() => {'url': url, 'type': type};

  @override
  String toString() => 'InboxMedia(url: $url, type: $type)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InboxMedia && other.url == url && other.type == type;

  @override
  int get hashCode => Object.hash(url, type);
}

/// The badge instructions a push carried.
///
/// Parsed and kept for the host to read; the inbox's own unread count is
/// separate. Every field is optional because a push sets only some of them, and
/// the two platforms fill different ones:
///
/// * iOS fills the four fields as the push set them.
/// * Android gives the push's notification count, in [notificationCount], and
///   leaves the other fields null.
final class InboxBadge {
  /// iOS only: the push's `aps.badge`.
  final int? apsBadge;

  /// iOS only: the Klaviyo badge configuration, such as `set_count`.
  final String? config;

  /// iOS only: the Klaviyo `badge_value`.
  final int? value;

  /// The push's `notification_count`. On Android this is the only field set.
  final int? notificationCount;

  /// Creates badge instructions. Every field is optional.
  const InboxBadge({
    this.apsBadge,
    this.config,
    this.value,
    this.notificationCount,
  });

  /// Create a badge from its bridge map. Every field tolerates absence.
  factory InboxBadge.fromMap(Map<String, dynamic> map) => InboxBadge(
        apsBadge: map['apsBadge'] as int?,
        config: map['config'] as String?,
        value: map['value'] as int?,
        notificationCount: map['notificationCount'] as int?,
      );

  /// Convert to the bridge map shape.
  Map<String, dynamic> toMap() => {
        'apsBadge': apsBadge,
        'config': config,
        'value': value,
        'notificationCount': notificationCount,
      };

  @override
  String toString() => 'InboxBadge(apsBadge: $apsBadge, config: $config, '
      'value: $value, notificationCount: $notificationCount)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InboxBadge &&
          other.apsBadge == apsBadge &&
          other.config == config &&
          other.value == value &&
          other.notificationCount == notificationCount;

  @override
  int get hashCode => Object.hash(apsBadge, config, value, notificationCount);
}
