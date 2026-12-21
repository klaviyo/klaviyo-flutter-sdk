import 'package:flutter/material.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

import '../inbox/inbox_api.dart';
import '../inbox/inbox_controller.dart';
import '../inbox/inbox_formatting.dart';
import '../widgets/test_id.dart';

/// Exercises the SDK's public Mobile Inbox API: `fetchInboxPage` with a page
/// size, cursor and types, `fetchInboxUnreadCount`, `updateInboxMessageState`
/// for read, unread, archive and unarchive, `trackInboxMessageClick`, the bulk
/// `updateInboxMessageStates`, `updateInboxMessageStatesByIds` and `clearInbox`,
/// and the `inboxChanged` stream.
///
/// This is a validation screen, not a customer inbox: it never opens deep links
/// or runs message actions. Tapping a message or an action only records the
/// click.
class InboxTab extends StatefulWidget {
  const InboxTab({super.key, this.api});

  /// The SDK calls to make. Defaults to the real SDK; tests pass fakes.
  final InboxApi? api;

  @override
  State<InboxTab> createState() => _InboxTabState();
}

class _InboxTabState extends State<InboxTab> with WidgetsBindingObserver {
  late final InboxController _controller;
  late final InboxApi _api;
  bool _diagnosticsExpanded = false;
  String? _expandedMessageId;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? InboxApi.fromSdk(KlaviyoSDK());
    _controller = InboxController(api: _api)..addListener(_onChanged);
    WidgetsBinding.instance.addObserver(this);
    _controller.start();
  }

  /// Changes made while the app was suspended are not replayed, so read again
  /// on resume.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _controller.refresh();
  }

  Future<void> _refreshFromUser() {
    _controller.dismissNotice();
    return _controller.refresh();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller
      ..removeListener(_onChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Inbox'),
        actions: [
          TestId(
            'inbox_page_size_stepper',
            merge: false,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Page ${_controller.pageSize}',
                  semanticsLabel: 'Page size ${_controller.pageSize}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                IconButton(
                  tooltip: 'Smaller pages',
                  onPressed: _controller.pageSize <= InboxController.minPageSize
                      ? null
                      : () => _controller.setPageSize(_controller.pageSize - 1),
                  icon: const Icon(Icons.remove),
                ),
                IconButton(
                  tooltip: 'Larger pages',
                  onPressed: _controller.pageSize >= InboxController.maxPageSize
                      ? null
                      : () => _controller.setPageSize(_controller.pageSize + 1),
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
          ),
          _moreMenu(context),
          TestId(
            'inbox_refresh_button',
            merge: false,
            child: IconButton(
              tooltip: 'Read the inbox again',
              onPressed: _refreshFromUser,
              icon: const Icon(Icons.refresh),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refreshFromUser,
        child: ListView(
          // Scrollable even when the content fits, so pull-to-refresh works on
          // an empty inbox.
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            _summaryCard(context),
            _filters(context),
            if (_controller.stateNotice != null) _stateNotice(context),
            if (_controller.isUnavailable)
              _unavailable(context)
            else if (_controller.errorMessage != null)
              _error(context),
            if (_controller.selectedIds.isNotEmpty) _selectionBar(context),
            ..._messageList(context),
            _footer(context),
          ],
        ),
      ),
    );
  }

  // MARK: Summary and diagnostics

  Widget _summaryCard(BuildContext context) {
    final theme = Theme.of(context);
    final headline = !_controller.hasLoaded
        ? 'Not fetched yet'
        : '${_controller.messages.length} '
            '${noun(_controller.messages.length, 'message')} in '
            '${_controller.pagesLoaded} '
            '${noun(_controller.pagesLoaded, 'page')}';

    return Card(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: TestId(
                    'inbox_pages_result',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(headline, style: theme.textTheme.titleMedium),
                        if (_controller.lastChangeAt != null)
                          Text(
                            'last change '
                            '${InboxFormatting.timeOnly(_controller.lastChangeAt!)}',
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                ),
                if (_controller.unreadCount > 0)
                  TestId(
                    'inbox_unread_badge',
                    merge: false,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: const BoxDecoration(
                        color: Color(0xFFD32F2F),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '${_controller.unreadCount}',
                        semanticsLabel:
                            '${_controller.unreadCount} unread, not archived',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const Divider(height: 20),
            TestId(
              'inbox_diagnostics_toggle',
              child: InkWell(
                onTap: () => setState(
                  () => _diagnosticsExpanded = !_diagnosticsExpanded,
                ),
                child: Row(
                  children: [
                    Icon(
                      _diagnosticsExpanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                    ),
                    const SizedBox(width: 4),
                    Text('Diagnostics', style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
            ),
            if (_diagnosticsExpanded) ...[
              const SizedBox(height: 8),
              _labeled(
                context,
                'SDK initialized',
                _api.isInitialized() ? 'Yes' : 'No',
                'inbox_sdk_initialized_text',
              ),
              _labeled(
                context,
                'Change signals',
                '${_controller.changeSignalCount}',
                'inbox_change_signal_count_text',
              ),
              _labeled(
                context,
                'Last change',
                InboxFormatting.dateTime(_controller.lastChangeAt) ?? 'None',
                'inbox_last_change_text',
              ),
              _labeled(
                context,
                'Next cursor',
                _controller.hasNextPage ? 'Present' : 'None (last page)',
                'inbox_next_cursor_text',
              ),
              _labeled(
                context,
                'Filters',
                'read ${_controller.readFilter.name}, '
                    'archive ${_controller.archiveFilter.name}, '
                    'types ${_controller.typesSelection.name}',
                'inbox_filters_text',
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _labeled(BuildContext context, String title, String value, String id) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: TestId(
        id,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.bodySmall),
            const Spacer(),
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // MARK: Filters

  Widget _filters(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        children: [
          _filterRow<InboxReadFilter>(
            context,
            label: 'Read',
            options: InboxReadFilter.values,
            selected: _controller.readFilter,
            name: (option) => option.name,
            tag: (name) => 'inbox_read_filter_$name',
            onSelect: _controller.setReadFilter,
          ),
          _filterRow<InboxArchiveFilter>(
            context,
            label: 'Archive',
            options: InboxArchiveFilter.values,
            selected: _controller.archiveFilter,
            name: (option) => option.name,
            tag: (name) => 'inbox_archive_filter_$name',
            onSelect: _controller.setArchiveFilter,
          ),
          _filterRow<InboxTypesSelection>(
            context,
            label: 'Types',
            options: InboxTypesSelection.values,
            selected: _controller.typesSelection,
            name: (option) => option.name,
            tag: (name) => 'inbox_types_${name}_button',
            onSelect: _controller.setTypesSelection,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TestId(
              'inbox_types_value',
              child: Text(
                'Types: ${_controller.typesSelection.name}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// One button per option, the selected one filled. Each is named by its enum
  /// value, so the buttons read the way the SDK's filters do.
  Widget _filterRow<T>(
    BuildContext context, {
    required String label,
    required List<T> options,
    required T selected,
    required String Function(T) name,
    required String Function(String) tag,
    required Future<void> Function(T) onSelect,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: Wrap(
              spacing: 8,
              children: [
                for (final option in options)
                  TestId(
                    tag(name(option)),
                    child: option == selected
                        ? FilledButton(
                            onPressed: () => onSelect(option),
                            child: Text(capitalize(name(option))),
                          )
                        : OutlinedButton(
                            onPressed: () => onSelect(option),
                            child: Text(capitalize(name(option))),
                          ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // MARK: Bulk changes

  Widget _moreMenu(BuildContext context) {
    return TestId(
      'inbox_more_menu',
      merge: false,
      child: PopupMenuButton<_BulkAction>(
        tooltip: 'More inbox actions',
        onSelected: _runBulkAction,
        itemBuilder: (context) => [
          PopupMenuItem(
            value: _BulkAction.markAllRead,
            child: TestId(
              'inbox_mark_all_read_button',
              child: const Text('Mark all read'),
            ),
          ),
          PopupMenuItem(
            value: _BulkAction.archiveAll,
            child: TestId(
              'inbox_archive_all_button',
              child: const Text('Archive all'),
            ),
          ),
          PopupMenuItem(
            value: _BulkAction.unarchiveAll,
            child: TestId(
              'inbox_unarchive_all_button',
              child: const Text('Unarchive all'),
            ),
          ),
          PopupMenuItem(
            value: _BulkAction.clearAll,
            child: TestId(
              'inbox_clear_all_button',
              child: const Text('Clear all'),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _runBulkAction(_BulkAction action) {
    switch (action) {
      case _BulkAction.markAllRead:
        return _controller.setStatesWhere(
          InboxMessageStateChange.read,
          InboxReadFilter.unread,
          InboxArchiveFilter.active,
        );
      case _BulkAction.archiveAll:
        return _controller.setStatesWhere(
          InboxMessageStateChange.archived,
          InboxReadFilter.all,
          InboxArchiveFilter.active,
        );
      case _BulkAction.unarchiveAll:
        return _controller.setStatesWhere(
          InboxMessageStateChange.unarchived,
          InboxReadFilter.all,
          InboxArchiveFilter.archived,
        );
      case _BulkAction.clearAll:
        return _confirmClearAll();
    }
  }

  Future<void> _confirmClearAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear the inbox?'),
        content: Text(
          'Removes every ${switch (_controller.typesSelection) {
            InboxTypesSelection.all => 'message',
            InboxTypesSelection.push => 'push message',
            InboxTypesSelection.unknown => 'unknown message',
          }} from this device.',
        ),
        actions: [
          TestId(
            'inbox_clear_all_cancel_button',
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
          ),
          TestId(
            'inbox_clear_all_confirm_button',
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Clear'),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) await _controller.clearAll();
  }

  Widget _selectionBar(BuildContext context) {
    final count = _controller.selectedIds.length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: TestId(
        'inbox_mark_selected_read_button',
        child: FilledButton(
          onPressed: () =>
              _controller.setSelectedStates(InboxMessageStateChange.read),
          child: Text('Mark $count selected read'),
        ),
      ),
    );
  }

  // MARK: Notices

  Widget _unavailable(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: TestId(
        'inbox_unavailable_text',
        child: Text(
          'Inbox not included in this build. The native inbox module is not '
          'linked into this app. On iOS, set KLAVIYO_INCLUDE_INBOX=true '
          '(an environment variable in ios/Podfile for CocoaPods, or in the '
          'build environment for Swift Package Manager). On Android, set '
          'klaviyoIncludeInbox=true in gradle.properties. Then rebuild.',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    );
  }

  Widget _stateNotice(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFFFBDADA),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: TestId(
        'inbox_state_notice',
        child: Text(
          _controller.stateNotice!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    );
  }

  Widget _error(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: TestId(
        'inbox_error_label',
        child: Text(
          'Inbox failed: ${_controller.errorMessage}',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    );
  }

  // MARK: Messages

  List<Widget> _messageList(BuildContext context) {
    if (!_controller.hasLoaded) {
      return [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_controller.isUnavailable) return const [];
    if (_controller.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
          child: TestId(
            'inbox_empty_label',
            child: Text(
              _emptyText(),
              style: TextStyle(color: Theme.of(context).disabledColor),
            ),
          ),
        ),
      ];
    }

    final widgets = <Widget>[];
    for (var index = 0; index < _controller.pages.length; index++) {
      final page = _controller.pages[index];
      widgets.add(_pageHeader(context, index, page.length));
      for (final message in page) {
        widgets.add(_messageRow(context, message));
      }
    }
    return widgets;
  }

  /// Marks where each `fetchInboxPage` call's messages start, so paging reads
  /// as pages stacking up.
  Widget _pageHeader(BuildContext context, int index, int count) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: TestId(
        'inbox_page_header_${index + 1}',
        child: Row(
          children: [
            Text(
              'Page ${index + 1}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const Spacer(),
            Text('$count ${noun(count, 'message')}'),
          ],
        ),
      ),
    );
  }

  Widget _messageRow(BuildContext context, InboxMessage message) {
    final theme = Theme.of(context);
    final expanded = _expandedMessageId == message.id;
    final isRead = message.state.isRead;

    return TestId(
      'inbox_message_${message.id}',
      merge: false,
      child: GestureDetector(
        child: Container(
          color: message.state.isArchived
              ? const Color(0xFFFBDADA)
              : isRead
                  ? theme.colorScheme.surfaceContainerHigh
                  : theme.colorScheme.surface,
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TestId(
                    'inbox_select_toggle_${message.id}',
                    child: Checkbox(
                      value: _controller.selectedIds.contains(message.id),
                      visualDensity: VisualDensity.compact,
                      onChanged: (_) => _controller.toggleSelected(message.id),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 5, right: 8),
                    child: CircleAvatar(
                      radius: 4,
                      backgroundColor:
                          isRead ? Colors.transparent : Colors.blue,
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _controller.trackClick(message.id),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            message.title ?? message.body ?? '(no title)',
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight:
                                  isRead ? FontWeight.normal : FontWeight.bold,
                            ),
                          ),
                          if (message.title != null && message.body != null)
                            Text(
                              message.body!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium,
                            ),
                          Text(
                            InboxFormatting.sortTime(message),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  TestId(
                    'inbox_read_toggle_${message.id}',
                    child: TextButton.icon(
                      onPressed: () => _controller.setMessageState(
                        message.id,
                        isRead
                            ? InboxMessageStateChange.unread
                            : InboxMessageStateChange.read,
                      ),
                      icon: Icon(
                        isRead
                            ? Icons.mark_email_unread
                            : Icons.mark_email_read,
                        size: 18,
                      ),
                      label: Text(isRead ? 'Mark unread' : 'Mark read'),
                    ),
                  ),
                  TestId(
                    'inbox_archive_toggle_${message.id}',
                    child: TextButton.icon(
                      onPressed: () => _controller.setMessageState(
                        message.id,
                        message.state.isArchived
                            ? InboxMessageStateChange.unarchived
                            : InboxMessageStateChange.archived,
                      ),
                      icon: Icon(
                        message.state.isArchived
                            ? Icons.unarchive
                            : Icons.archive,
                        size: 18,
                      ),
                      label: Text(
                        message.state.isArchived ? 'Unarchive' : 'Archive',
                      ),
                    ),
                  ),
                  const Spacer(),
                  TestId(
                    'inbox_details_button_${message.id}',
                    child: TextButton(
                      onPressed: () => setState(() {
                        _expandedMessageId = expanded ? null : message.id;
                      }),
                      child: Text(expanded ? 'Hide details' : 'Details'),
                    ),
                  ),
                ],
              ),
              if (expanded) _details(context, message),
            ],
          ),
        ),
      ),
    );
  }

  /// The raw SDK values, kept for validation but out of the way until asked for.
  Widget _details(BuildContext context, InboxMessage message) {
    final content = message.content;
    final fields = <MapEntry<String, String?>>[
      MapEntry('id', message.id),
      MapEntry('type', message.type.name),
      MapEntry('delivery', message.delivery.rawValue),
      MapEntry('sentAt', InboxFormatting.dateTime(message.sentAt)),
      MapEntry('thumbnailUrl', message.thumbnailUrl),
      MapEntry(
        'defaultDestination',
        InboxFormatting.destination(message.defaultDestination),
      ),
      MapEntry('isRead', '${message.state.isRead}'),
      MapEntry('isArchived', '${message.state.isArchived}'),
      // Content-specific fields, by what the message carries.
      ...switch (content) {
        PushContent() => [
            MapEntry('content.title', content.title),
            MapEntry('content.body', content.body),
            MapEntry(
              'receivedAt',
              InboxFormatting.dateTime(content.receivedAt),
            ),
            MapEntry('media', InboxFormatting.media(content)),
            MapEntry('badge', InboxFormatting.badge(content)),
          ],
        UnknownContent() => [
            MapEntry('content.rawType', content.rawType),
            MapEntry('content.json', content.json),
          ],
      },
    ];

    return Padding(
      padding: const EdgeInsets.only(left: 20, top: 8),
      child: TestId(
        'inbox_message_details_${message.id}',
        merge: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final field in fields)
              if (field.value != null && field.value!.isNotEmpty)
                _detailLine(context, field.key, field.value!),
            if (content is PushContent) ...[
              for (var i = 0; i < content.actions.length; i++)
                _detailLine(
                  context,
                  'action ${i + 1} (${content.actions[i].id})',
                  '${content.actions[i].label}: '
                      '${InboxFormatting.destination(content.actions[i].destination)}',
                ),
              for (final entry in InboxFormatting.customData(content))
                _detailLine(context, 'customData.${entry.key}', entry.value),
            ],
            for (final entry in InboxFormatting.attribution(message))
              _detailLine(context, 'attribution.${entry.key}', entry.value),
            if (content is PushContent)
              Wrap(
                spacing: 8,
                children: [
                  for (final action in content.actions)
                    TestId(
                      'inbox_action_${action.id}',
                      child: OutlinedButton(
                        onPressed: () => _controller.trackClick(
                          message.id,
                          actionId: action.id,
                        ),
                        child: Text('Click: ${action.label}'),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _detailLine(BuildContext context, String title, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              value,
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }

  // MARK: Footer

  Widget _footer(BuildContext context) {
    final nextPage = _controller.pagesLoaded + 1;
    final children = <Widget>[];

    if (_controller.isLoading &&
        _controller.hasLoaded &&
        _controller.messages.isNotEmpty) {
      children.add(
        TestId(
          'inbox_loading_next_page_text',
          merge: false,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Text('Loading page $nextPage...'),
            ],
          ),
        ),
      );
    } else if (_controller.hasNextPage) {
      children.add(
        TestId(
          'inbox_fetch_next_page_button',
          child: OutlinedButton(
            onPressed: _controller.loadNextPage,
            child: Text('Load page $nextPage'),
          ),
        ),
      );
    } else if (_controller.hasLoaded && _controller.messages.isNotEmpty) {
      children.add(const Text('End of inbox'));
    }

    if (_controller.hasLoaded && _controller.messages.isNotEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: TestId(
            'inbox_page_count_text',
            child: Text(
              '${_controller.messages.length} messages - '
              '${_controller.pagesLoaded} '
              '${noun(_controller.pagesLoaded, 'page')} - '
              'page size ${_controller.pageSize}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Column(children: children),
    );
  }

  /// Why there is nothing to show, in the order the SDK needs things in place.
  String _emptyText() {
    if (!_api.isInitialized()) {
      return 'The SDK is not initialized, so fetchInboxPage returns an empty '
          'page. Set a company ID and initialize on the Profile tab first.';
    }
    if (_controller.readFilter == InboxReadFilter.unread &&
        _controller.unreadCount == 0) {
      return 'No unread messages. Try the "All" read filter, or send a push.';
    }
    return 'The page is empty. Send a Klaviyo push to this device, then pull '
        'to refresh. Messages appear only once the SDK has captured a push.';
  }

  static String capitalize(String value) =>
      value.isEmpty ? value : value[0].toUpperCase() + value.substring(1);

  static String noun(int count, String singular) =>
      count == 1 ? singular : '${singular}s';
}

/// An entry in the app bar's more menu.
enum _BulkAction { markAllRead, archiveAll, unarchiveAll, clearAll }
