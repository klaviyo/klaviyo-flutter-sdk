/// Whether an inbox message has been read and whether it has been archived.
///
/// The two are independent: archiving a message leaves it read or unread. To
/// change them, use [InboxMessageStateChange].
final class InboxMessageState {
  /// Whether the message has been read.
  final bool isRead;

  /// Whether the message has been archived.
  final bool isArchived;

  /// Creates a message state.
  const InboxMessageState({required this.isRead, required this.isArchived});

  /// Create a state from its bridge map.
  ///
  /// Throws an [ArgumentError] when either flag is missing or not a boolean:
  /// nothing is defaulted in its place.
  factory InboxMessageState.fromMap(Map<String, dynamic> map) {
    final isRead = map['isRead'];
    final isArchived = map['isArchived'];
    if (isRead is! bool) {
      throw ArgumentError("Missing required field 'isRead' in inbox state");
    }
    if (isArchived is! bool) {
      throw ArgumentError("Missing required field 'isArchived' in inbox state");
    }
    return InboxMessageState(isRead: isRead, isArchived: isArchived);
  }

  /// Convert to the bridge map shape.
  Map<String, dynamic> toMap() => {'isRead': isRead, 'isArchived': isArchived};

  @override
  String toString() =>
      'InboxMessageState(isRead: $isRead, isArchived: $isArchived)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InboxMessageState &&
          other.isRead == isRead &&
          other.isArchived == isArchived;

  @override
  int get hashCode => Object.hash(isRead, isArchived);
}
