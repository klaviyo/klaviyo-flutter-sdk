import 'package:flutter/foundation.dart';

import 'inbox_content.dart';
import 'inbox_filters.dart';

/// Which messages a bulk call such as [KlaviyoSDK.updateInboxMessageStates]
/// applies to, by read state, archived state and message type.
///
/// Unlike [KlaviyoSDK.fetchInboxPage], whose archive filter leaves archived
/// messages out unless it asks for them, a filter has no default: a call that
/// changes many messages always says which ones. Build one with
/// [InboxFilter.where], or use [InboxFilter.allMessages] for every message.
final class InboxFilter {
  /// Whether read messages, unread messages, or both match.
  final InboxReadFilter readFilter;

  /// Whether archived messages, messages that are not archived, or both match.
  final InboxArchiveFilter archiveFilter;

  /// The message types that match. Null matches every type, including
  /// [InboxMessageType.unknown]. An empty set matches nothing.
  final Set<InboxMessageType>? types;

  /// Creates a filter. Null [types] matches every type.
  const InboxFilter({
    required this.readFilter,
    required this.archiveFilter,
    this.types,
  });

  /// Matches every message of every type, read or unread, archived or not.
  static const InboxFilter allMessages = InboxFilter(
    readFilter: InboxReadFilter.all,
    archiveFilter: InboxArchiveFilter.all,
  );

  /// Matches the messages in the given read and archive states.
  ///
  /// [read] narrows on whether a message is read; [archive] on whether it is
  /// archived. They are independent, so
  /// `where(InboxReadFilter.unread, InboxArchiveFilter.active)` means "unread
  /// and not archived". [types] narrows to those message types; null, the
  /// default, matches every type.
  static InboxFilter where(
    InboxReadFilter read,
    InboxArchiveFilter archive, {
    Set<InboxMessageType>? types,
  }) =>
      InboxFilter(readFilter: read, archiveFilter: archive, types: types);

  /// The map the native bridge expects.
  Map<String, dynamic> toMap() => {
        'readFilter': readFilter.wireValue,
        'archiveFilter': archiveFilter.wireValue,
        if (types case final selected?)
          'types': selected.map((type) => type.wireValue).toList(),
      };

  @override
  String toString() => 'InboxFilter(read: ${readFilter.name}, '
      'archive: ${archiveFilter.name}, '
      'types: ${types == null ? 'all' : types!.map((t) => t.name).toList()})';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InboxFilter &&
          other.readFilter == readFilter &&
          other.archiveFilter == archiveFilter &&
          setEquals(other.types, types);

  @override
  int get hashCode => Object.hash(
        readFilter,
        archiveFilter,
        types == null ? null : Object.hashAllUnordered(types!),
      );
}
