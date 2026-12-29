/// A local state change an inbox message can be put through.
///
/// Read and archived are independent, so archiving a message leaves it read or
/// unread. Applying a state a message is already in changes nothing.
enum InboxMessageStateChange {
  /// Mark the message read.
  read,

  /// Mark the message unread.
  unread,

  /// Archive the message.
  archived,

  /// Take the message out of the archive.
  unarchived;

  /// The value the native bridge expects for this state.
  String get wireValue => name;
}
