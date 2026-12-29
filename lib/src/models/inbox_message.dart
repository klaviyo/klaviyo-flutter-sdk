import 'inbox_bridge_parsing.dart';
import 'inbox_content.dart';
import 'inbox_destination.dart';
import 'inbox_message_state.dart';

/// How a message reached the inbox.
///
/// Like [InboxDestinationType], this is a raw-value type rather than a Dart
/// enum so a later native release can add a delivery without breaking callers.
final class InboxMessageDelivery {
  /// The value the native SDKs use for this delivery.
  ///
  /// One of `captured`, `server` or `external` today, but callers must not
  /// assume that set is closed.
  final String rawValue;

  /// Creates a delivery from the value the native SDKs use for it.
  const InboxMessageDelivery(this.rawValue);

  /// Captured on this device from a delivered push.
  static const InboxMessageDelivery captured = InboxMessageDelivery('captured');

  /// Fetched from Klaviyo's servers.
  static const InboxMessageDelivery server = InboxMessageDelivery('server');

  /// Supplied by the host app.
  static const InboxMessageDelivery external = InboxMessageDelivery('external');

  @override
  String toString() => 'InboxMessageDelivery($rawValue)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InboxMessageDelivery && other.rawValue == rawValue;

  @override
  int get hashCode => rawValue.hashCode;
}

/// A message in the Mobile Inbox: an envelope every message has, and typed
/// [content].
///
/// This is the normalized shape both native SDKs expose. It carries no raw
/// APNs/FCM payload and no persistence types: only the fields below, already
/// mapped by the native layer.
final class InboxMessage {
  /// Opaque message ID. Stable for the life of the message.
  final String id;

  /// What the message carries: [PushContent] for a push, or [UnknownContent]
  /// for a type this version of the SDK has no case for. A push whose stored
  /// content cannot be read is still [PushContent], with defaults.
  final InboxContent content;

  /// The title for the list row, when the message has one. May be a preview of
  /// the content's full text.
  final String? title;

  /// The body for the list row, when the message has one. May be a preview of
  /// the content's full text.
  final String? body;

  /// An image to show in the list row, or null when the message has none or
  /// its media is not an image.
  ///
  /// The host downloads and caches the image; only the URL is stored.
  final String? thumbnailUrl;

  /// What tapping the message does.
  final InboxDestination defaultDestination;

  /// Server send time, and the sort key.
  ///
  /// Always present: both native SDKs drop a push without a valid timestamp
  /// rather than storing a message without one. UTC: the native SDKs report
  /// epoch milliseconds, which denote an instant. Call [DateTime.toLocal] to
  /// render it in the device's time zone.
  final DateTime sentAt;

  /// How the message reached the inbox.
  final InboxMessageDelivery delivery;

  /// Whether the message has been read and whether it has been archived.
  final InboxMessageState state;

  /// Every entry of the push's tracking data except the device token, with
  /// values as strings.
  final Map<String, String> attribution;

  /// Creates an inbox message.
  const InboxMessage({
    required this.id,
    required this.content,
    this.title,
    this.body,
    this.thumbnailUrl,
    required this.defaultDestination,
    required this.sentAt,
    required this.delivery,
    required this.state,
    this.attribution = const {},
  });

  /// The kind of content the message carries, derived from [content].
  InboxMessageType get type => content.type;

  /// Create a message from the bridge map the native layer sends.
  ///
  /// Required fields are validated: a map missing one cannot be turned into a
  /// message and throws an [ArgumentError] rather than yielding a message with
  /// invented values. That includes [sentAt], which both native SDKs always
  /// populate. Optional fields tolerate absence. Timestamps arrive as epoch
  /// milliseconds and are converted to UTC [DateTime]s.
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
    final state = map['state'];
    if (state is! Map) {
      throw ArgumentError("Missing required field 'state' in inbox message");
    }
    final content = map['content'];
    if (content is! Map) {
      throw ArgumentError("Missing required field 'content' in inbox message");
    }

    final sentAt = epochMillisToUtc(map['sentAt']);
    if (sentAt == null) {
      throw ArgumentError(
        "Missing or invalid required field 'sentAt' in inbox message",
      );
    }

    return InboxMessage(
      id: _requireString(map, 'id'),
      content: InboxContent.fromMap(Map<String, dynamic>.from(content)),
      title: map['title'] as String?,
      body: map['body'] as String?,
      thumbnailUrl: map['thumbnailUrl'] as String?,
      defaultDestination: InboxDestination.fromMap(
        Map<String, dynamic>.from(destination),
      ),
      sentAt: sentAt,
      delivery: InboxMessageDelivery(_requireString(map, 'delivery')),
      state: InboxMessageState.fromMap(Map<String, dynamic>.from(state)),
      attribution: stringMapFromBridge(map['attribution']),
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
        'content': content.toMap(),
        'title': title,
        'body': body,
        'thumbnailUrl': thumbnailUrl,
        'defaultDestination': defaultDestination.toMap(),
        'sentAt': sentAt.millisecondsSinceEpoch,
        'delivery': delivery.rawValue,
        'state': state.toMap(),
        'attribution': attribution,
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

  @override
  String toString() => 'InboxMessage(id: $id, type: ${type.name}, '
      'delivery: ${delivery.rawValue}, state: $state)';

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! InboxMessage) return false;

    if (other.id != id ||
        other.content != content ||
        other.title != title ||
        other.body != body ||
        other.thumbnailUrl != thumbnailUrl ||
        other.defaultDestination != defaultDestination ||
        other.sentAt != sentAt ||
        other.delivery != delivery ||
        other.state != state ||
        other.attribution.length != attribution.length) {
      return false;
    }

    for (final entry in attribution.entries) {
      if (other.attribution[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        id,
        content,
        title,
        body,
        thumbnailUrl,
        defaultDestination,
        sentAt,
        delivery,
        state,
        // MapEntry has identity equality, so hash each key/value pair explicitly
        // rather than the entries themselves.
        Object.hashAllUnordered(
          attribution.entries
              .map((entry) => Object.hash(entry.key, entry.value)),
        ),
      );
}
