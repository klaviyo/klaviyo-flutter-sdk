import 'inbox_action.dart';
import 'inbox_destination.dart';

/// Where an inbox message came from.
///
/// Like [InboxDestinationType], this is a raw-value type rather than a Dart
/// enum so a later native release can add a source without breaking callers.
class InboxMessageSource {
  /// The value the native SDKs use for this source.
  ///
  /// One of `captured`, `server` or `external` today, but callers must not
  /// assume that set is closed.
  final String rawValue;

  const InboxMessageSource(this.rawValue);

  /// Captured on this device from a delivered push.
  static const InboxMessageSource captured = InboxMessageSource('captured');

  /// Fetched from Klaviyo's servers.
  static const InboxMessageSource server = InboxMessageSource('server');

  /// Supplied by the host app.
  static const InboxMessageSource external = InboxMessageSource('external');

  @override
  String toString() => 'InboxMessageSource($rawValue)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InboxMessageSource && other.rawValue == rawValue;

  @override
  int get hashCode => rawValue.hashCode;
}

/// A message in the Mobile Inbox.
///
/// This is the normalized shape both native SDKs expose. It carries no raw
/// APNs/FCM payload and no persistence types: only the fields below, already
/// mapped by the native layer.
class InboxMessage {
  /// Opaque message ID. Stable for the life of the message.
  final String id;

  /// The message title, when the push carried one.
  final String? title;

  /// The message body, when the push carried one.
  final String? body;

  /// What tapping the message does.
  final InboxDestination defaultDestination;

  /// The media URL to display alongside the message.
  ///
  /// The host downloads and caches the media; only the URL is stored.
  final String? mediaUrl;

  /// The media's MIME type, when known.
  final String? mediaType;

  /// The push's custom key/value data, as strings.
  final Map<String, String> customData;

  /// The message's action buttons, in the order the push configured them.
  final List<InboxAction> actions;

  /// Server send time.
  ///
  /// Always present: both native SDKs drop a push without a valid timestamp
  /// rather than storing a message without one. UTC: the native SDKs report
  /// epoch milliseconds, which denote an instant. Call [DateTime.toLocal] to
  /// render it in the device's time zone.
  final DateTime sentAt;

  /// When this device captured the message.
  ///
  /// Always present, like [sentAt]. UTC, so call [DateTime.toLocal] to render
  /// it in the device's time zone.
  final DateTime receivedAt;

  /// The push's collapse identifier, where the platform exposes one.
  final String? collapseId;

  /// The app-icon badge count the push requested, or null when it requested no
  /// badge change.
  ///
  /// iOS only: the Klaviyo `badge_value` when the push set one, otherwise
  /// `aps.badge`. Android has no per-message badge, so it is always null there.
  /// This is not the inbox's unread count: use
  /// [KlaviyoSDK.fetchInboxUnreadCount] for that.
  final int? badge;

  /// Whether the message has been read.
  final bool isRead;

  /// Whether the message has been archived.
  final bool isArchived;

  /// Where the message came from.
  final InboxMessageSource source;

  const InboxMessage({
    required this.id,
    this.title,
    this.body,
    required this.defaultDestination,
    this.mediaUrl,
    this.mediaType,
    this.customData = const {},
    this.actions = const [],
    required this.sentAt,
    required this.receivedAt,
    this.collapseId,
    this.badge,
    required this.isRead,
    required this.isArchived,
    required this.source,
  });

  /// Create a message from the bridge map the native layer sends.
  ///
  /// Required fields are validated: a map missing one cannot be turned into a
  /// message and throws an [ArgumentError] rather than yielding a message with
  /// invented values. That includes [sentAt] and [receivedAt], which both
  /// native SDKs always populate. Optional fields tolerate absence. Timestamps
  /// arrive as epoch milliseconds and are converted to UTC [DateTime]s.
  ///
  /// Prefer [tryFromMap] when parsing a page: a single unusable message should
  /// not cost the caller the whole page.
  factory InboxMessage.fromMap(Map<String, dynamic> map) {
    final destination = map['defaultDestination'];
    if (destination is! Map) {
      throw ArgumentError(
        "Missing required field 'defaultDestination' in inbox message",
      );
    }

    final sentAt = _requireEpochMillis(map, 'sentAt');
    final receivedAt = _requireEpochMillis(map, 'receivedAt');

    return InboxMessage(
      id: _requireString(map, 'id'),
      title: map['title'] as String?,
      body: map['body'] as String?,
      defaultDestination: InboxDestination.fromMap(
        Map<String, dynamic>.from(destination),
      ),
      mediaUrl: map['mediaUrl'] as String?,
      mediaType: map['mediaType'] as String?,
      customData: _stringMap(map['customData']),
      actions: _actionList(map['actions']),
      sentAt: sentAt,
      receivedAt: receivedAt,
      collapseId: map['collapseId'] as String?,
      badge: map['badge'] as int?,
      isRead: _requireBool(map, 'isRead'),
      isArchived: _requireBool(map, 'isArchived'),
      source: InboxMessageSource(_requireString(map, 'source')),
    );
  }

  /// Create a message from the bridge map, or null when it is unusable.
  ///
  /// Same validation as [fromMap], but the failure is reported as a null
  /// result instead of an exception, so a page can skip one malformed message
  /// and keep the rest — and its cursor — usable. A required field that is
  /// missing or of the wrong type makes the message unusable; nothing is
  /// defaulted in its place.
  static InboxMessage? tryFromMap(Map<String, dynamic> map) {
    try {
      return InboxMessage.fromMap(map);
    } on ArgumentError {
      return null;
    } on TypeError {
      // A field of the wrong type, such as `title: 42`, fails a cast in
      // [fromMap] rather than raising an ArgumentError.
      return null;
    }
  }

  /// Convert to the bridge map shape.
  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'body': body,
        'defaultDestination': defaultDestination.toMap(),
        'mediaUrl': mediaUrl,
        'mediaType': mediaType,
        'customData': customData,
        'actions': actions.map((action) => action.toMap()).toList(),
        'sentAt': sentAt.millisecondsSinceEpoch,
        'receivedAt': receivedAt.millisecondsSinceEpoch,
        'collapseId': collapseId,
        'badge': badge,
        'isRead': isRead,
        'isArchived': isArchived,
        'source': source.rawValue,
      };

  /// Reads a required non-empty string, throwing a descriptive error when it is
  /// missing or the wrong type.
  static String _requireString(Map<String, dynamic> map, String key) {
    final value = map[key];
    if (value is! String || value.isEmpty) {
      throw ArgumentError("Missing required field '$key' in inbox message");
    }
    return value;
  }

  static bool _requireBool(Map<String, dynamic> map, String key) {
    final value = map[key];
    if (value is! bool) {
      throw ArgumentError("Missing required field '$key' in inbox message");
    }
    return value;
  }

  /// Reads a required epoch-millisecond timestamp as a UTC [DateTime].
  ///
  /// Both native SDKs guarantee these fields, so anything absent, malformed or
  /// outside the range a [DateTime] can represent makes the message unusable
  /// rather than yielding a null timestamp downstream code would have to guard.
  static DateTime _requireEpochMillis(Map<String, dynamic> map, String key) {
    final value = _epochMillis(map[key]);
    if (value == null) {
      throw ArgumentError(
        "Missing or invalid required field '$key' in inbox message",
      );
    }
    return value;
  }

  /// Converts a bridge map to `Map<String, String>`.
  ///
  /// The native contract is already `Map<String, String>`; keys and values are
  /// coerced through `toString()` so one unexpected scalar cannot drop a whole
  /// page of messages.
  static Map<String, String> _stringMap(dynamic value) {
    if (value is! Map) return const {};
    return value.map(
      (key, entryValue) => MapEntry(key.toString(), entryValue.toString()),
    );
  }

  /// Converts the bridge action list, preserving its order.
  static List<InboxAction> _actionList(dynamic value) {
    if (value is! List) return const [];
    return value
        .whereType<Map>()
        .map((action) => InboxAction.fromMap(Map<String, dynamic>.from(action)))
        .toList(growable: false);
  }

  /// Converts epoch milliseconds to a UTC [DateTime], or null.
  ///
  /// Tolerant of representation: accepts an int or a whole-valued double, and
  /// ignores anything else, including a value outside the range a [DateTime]
  /// can represent. Callers decide whether null is acceptable.
  static DateTime? _epochMillis(dynamic value) {
    final int? millis;
    if (value is int) {
      millis = value;
    } else if (value is double && value == value.truncateToDouble()) {
      millis = value.toInt();
    } else {
      return null;
    }

    try {
      return DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
    } on ArgumentError {
      // RangeError is an ArgumentError, so this covers an out-of-range value
      // as well as any malformed input.
      return null;
    }
  }

  @override
  String toString() => 'InboxMessage(id: $id, source: ${source.rawValue}, '
      'isRead: $isRead, isArchived: $isArchived)';

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! InboxMessage) return false;

    if (other.id != id ||
        other.title != title ||
        other.body != body ||
        other.defaultDestination != defaultDestination ||
        other.mediaUrl != mediaUrl ||
        other.mediaType != mediaType ||
        other.sentAt != sentAt ||
        other.receivedAt != receivedAt ||
        other.collapseId != collapseId ||
        other.badge != badge ||
        other.isRead != isRead ||
        other.isArchived != isArchived ||
        other.source != source ||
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
        id,
        title,
        body,
        defaultDestination,
        mediaUrl,
        mediaType,
        // MapEntry has identity equality, so hash each key/value pair explicitly
        // rather than the entries themselves.
        Object.hashAllUnordered(
          customData.entries
              .map((entry) => Object.hash(entry.key, entry.value)),
        ),
        Object.hashAll(actions),
        sentAt,
        receivedAt,
        collapseId,
        badge,
        isRead,
        isArchived,
        source,
      );
}
