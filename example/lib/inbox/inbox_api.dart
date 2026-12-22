import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

/// Fetches one inbox page. Mirrors `KlaviyoSDK.fetchInboxPage`.
typedef InboxPageFetch = Future<InboxPage> Function({
  required int pageSize,
  String? cursor,
  required InboxReadFilter readFilter,
  required InboxArchiveFilter archiveFilter,
  Set<InboxMessageType>? types,
});

/// The SDK calls the Inbox tab makes, behind one seam so widget tests can
/// supply fakes instead of a platform channel.
class InboxApi {
  const InboxApi({
    required this.isInitialized,
    required this.fetchPage,
    required this.fetchUnreadCount,
    required this.updateMessageState,
    required this.trackMessageClick,
    required this.updateMessageStates,
    required this.updateMessageStatesByIds,
    required this.clearInbox,
    required this.onInboxChanged,
  });

  /// The real SDK, as the Inbox tab uses it.
  factory InboxApi.fromSdk(KlaviyoSDK sdk) => InboxApi(
        isInitialized: () => sdk.isInitialized,
        fetchPage: ({
          required int pageSize,
          String? cursor,
          required InboxReadFilter readFilter,
          required InboxArchiveFilter archiveFilter,
          Set<InboxMessageType>? types,
        }) =>
            sdk.fetchInboxPage(
          pageSize: pageSize,
          cursor: cursor,
          readFilter: readFilter,
          archiveFilter: archiveFilter,
          types: types,
        ),
        fetchUnreadCount: ({Set<InboxMessageType>? types}) =>
            sdk.fetchInboxUnreadCount(types: types),
        updateMessageState: sdk.updateInboxMessageState,
        trackMessageClick: (messageId, {String? actionId}) =>
            sdk.trackInboxMessageClick(messageId, actionId: actionId),
        updateMessageStates: sdk.updateInboxMessageStates,
        updateMessageStatesByIds: sdk.updateInboxMessageStatesByIds,
        clearInbox: ({Set<InboxMessageType>? types}) =>
            sdk.clearInbox(types: types),
        onInboxChanged: () => sdk.inboxChanged,
      );

  /// Whether the SDK has been initialized, so inbox calls can be made.
  final bool Function() isInitialized;

  /// Reads one page of the current company's messages.
  final InboxPageFetch fetchPage;

  /// Counts the current company's unread, unarchived messages of [types]
  /// (every type when null).
  final Future<int> Function({Set<InboxMessageType>? types}) fetchUnreadCount;

  /// Applies a state to one message. True when the device has the message.
  final Future<bool> Function(String messageId, InboxMessageStateChange state)
      updateMessageState;

  /// Records a click on a message, or on one of its actions when [actionId] is
  /// given. True when the click was queued.
  final Future<bool> Function(String messageId, {String? actionId})
      trackMessageClick;

  /// Applies a state to every message matching a filter. Returns how many
  /// changed.
  final Future<int> Function(InboxMessageStateChange state, InboxFilter filter)
      updateMessageStates;

  /// Applies a state to the messages with the given IDs. Returns how many
  /// changed.
  final Future<int> Function(
    InboxMessageStateChange state,
    List<String> messageIds,
  ) updateMessageStatesByIds;

  /// Removes the current company's messages of [types] (every type when null).
  /// Returns how many were removed.
  final Future<int> Function({Set<InboxMessageType>? types}) clearInbox;

  /// The SDK's best-effort "the inbox may have changed" signal.
  final Stream<void> Function() onInboxChanged;
}
