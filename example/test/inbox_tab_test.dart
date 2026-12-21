import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';
import 'package:klaviyo_flutter_sdk_example/inbox/inbox_api.dart';
import 'package:klaviyo_flutter_sdk_example/tabs/inbox_tab.dart';

/// An inbox API that answers from memory, so the tab can be tested without a
/// platform channel.
class _FakeInboxApi {
  _FakeInboxApi({
    this.isInitialized = true,
    List<InboxMessage>? messages,
    this.unreadCount = 0,
    this.fetchError,
  }) : messages = messages ?? [];

  final bool isInitialized;
  List<InboxMessage> messages;

  /// When set, a page read answers from these pages in order, and the cursor
  /// is the index of the page to read next.
  List<List<InboxMessage>>? pages;
  int unreadCount;
  Object? fetchError;

  int fetchCalls = 0;
  int countCalls = 0;
  final List<(String, InboxMessageStateChange)> stateCalls = [];
  bool? lastUpdateResult;
  final List<(String, String?)> clickCalls = [];
  bool clickResult = true;
  final List<(InboxMessageStateChange, InboxFilter)> bulkCalls = [];
  final List<(InboxMessageStateChange, List<String>)> idsCalls = [];
  final List<Set<InboxMessageType>?> clearCalls = [];
  final List<Set<InboxMessageType>?> fetchTypes = [];
  final List<Set<InboxMessageType>?> countTypes = [];
  int bulkResult = 3;

  /// When set, a page read waits on it, so a test can hold a fetch open.
  Completer<void>? fetchGate;

  /// When set, a bulk change by filter or by ID waits on it.
  Completer<void>? bulkGate;

  /// When set, a single-message state change waits on it.
  Completer<void>? stateGate;
  final _changes = StreamController<void>.broadcast();

  InboxApi build() => InboxApi(
        isInitialized: () => isInitialized,
        fetchPage: ({
          required int pageSize,
          String? cursor,
          required InboxReadFilter readFilter,
          required InboxArchiveFilter archiveFilter,
          Set<InboxMessageType>? types,
        }) async {
          fetchCalls++;
          fetchTypes.add(types);
          await fetchGate?.future;
          final error = fetchError;
          if (error != null) throw error;
          final paged = pages;
          if (paged != null) {
            final index = cursor == null ? 0 : int.parse(cursor);
            return InboxPage(
              messages: paged[index],
              nextCursor: index + 1 < paged.length ? '${index + 1}' : null,
            );
          }
          return InboxPage(messages: messages, nextCursor: null);
        },
        fetchUnreadCount: ({Set<InboxMessageType>? types}) async {
          countCalls++;
          countTypes.add(types);
          return unreadCount;
        },
        updateMessageState: (id, state) async {
          stateCalls.add((id, state));
          await stateGate?.future;
          return lastUpdateResult ?? true;
        },
        trackMessageClick: (id, {String? actionId}) async {
          clickCalls.add((id, actionId));
          return clickResult;
        },
        updateMessageStates: (state, filter) async {
          bulkCalls.add((state, filter));
          await bulkGate?.future;
          return bulkResult;
        },
        updateMessageStatesByIds: (state, ids) async {
          idsCalls.add((state, ids));
          await bulkGate?.future;
          return ids.length;
        },
        clearInbox: ({Set<InboxMessageType>? types}) async {
          clearCalls.add(types);
          return bulkResult;
        },
        onInboxChanged: () => _changes.stream,
      );

  void emitChange() => _changes.add(null);

  Future<void> close() => _changes.close();
}

InboxMessage _message({
  String id = 'msg-1',
  String? title = 'Hello',
  String? body = 'World',
  bool isRead = false,
  bool isArchived = false,
  List<InboxAction> actions = const [],
  Map<String, String> customData = const {},
  Map<String, String> attribution = const {},
  InboxContent? content,
}) =>
    InboxMessage(
      id: id,
      title: title,
      body: body,
      defaultDestination: const InboxDestination(
        type: InboxDestinationType.deepLink,
        url: 'app://product/1',
      ),
      content: content ??
          PushContent(
            actions: actions,
            customData: customData,
            receivedAt: DateTime.utc(2026, 11, 23, 10, 41, 5),
          ),
      sentAt: DateTime.utc(2026, 11, 23, 10, 41, 2),
      delivery: InboxMessageDelivery.captured,
      state: InboxMessageState(isRead: isRead, isArchived: isArchived),
      attribution: attribution,
    );

Future<void> _pumpTab(WidgetTester tester, _FakeInboxApi fake) async {
  await tester.pumpWidget(MaterialApp(home: InboxTab(api: fake.build())));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows a message with its test IDs', (tester) async {
    final semantics = tester.ensureSemantics();
    final fake = _FakeInboxApi(messages: [_message()], unreadCount: 1);
    await _pumpTab(tester, fake);

    for (final id in [
      'inbox_pages_result',
      'inbox_unread_badge',
      'inbox_read_filter_all',
      'inbox_read_filter_unread',
      'inbox_read_filter_read',
      'inbox_archive_filter_active',
      'inbox_archive_filter_archived',
      'inbox_archive_filter_all',
      'inbox_page_header_1',
      'inbox_message_msg-1',
      'inbox_read_toggle_msg-1',
      'inbox_archive_toggle_msg-1',
      'inbox_details_button_msg-1',
      'inbox_page_count_text',
      'inbox_more_menu',
      'inbox_types_all_button',
      'inbox_types_push_button',
      'inbox_types_unknown_button',
      'inbox_types_value',
      'inbox_select_toggle_msg-1',
    ]) {
      expect(find.bySemanticsIdentifier(id), findsOneWidget, reason: id);
      expect(find.byKey(ValueKey(id)), findsOneWidget, reason: id);
    }
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('World'), findsOneWidget);
    expect(find.text('End of inbox'), findsOneWidget);
    expect(fake.fetchCalls, 1);
    expect(fake.countCalls, 1);

    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('marks a message read, then re-reads', (tester) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);

    await tester.tap(find.byKey(const ValueKey('inbox_read_toggle_msg-1')));
    await tester.pumpAndSettle();

    expect(fake.stateCalls, [('msg-1', InboxMessageStateChange.read)]);
    // The initial read, then the read after the change.
    expect(fake.fetchCalls, 2);
    // No notice: the message existed.
    expect(find.byKey(const ValueKey('inbox_state_notice')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('archives an archived message when asked to unarchive', (
    tester,
  ) async {
    final fake = _FakeInboxApi(messages: [_message(isArchived: true)]);
    await _pumpTab(tester, fake);

    expect(find.text('Unarchive'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('inbox_archive_toggle_msg-1')));
    await tester.pumpAndSettle();

    expect(fake.stateCalls, [('msg-1', InboxMessageStateChange.unarchived)]);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('reports a message the device does not have', (tester) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    fake.lastUpdateResult = false;
    await _pumpTab(tester, fake);

    await tester.tap(find.byKey(const ValueKey('inbox_read_toggle_msg-1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('inbox_state_notice')), findsOneWidget);
    expect(find.textContaining('not on this device'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('shows the envelope fields and the attribution in details', (
    tester,
  ) async {
    final fake = _FakeInboxApi(
      messages: [
        _message(attribution: {'tm': 'tm-1', r'$flow': 'F1'}),
      ],
    );
    await _pumpTab(tester, fake);

    await tester.tap(find.byKey(const ValueKey('inbox_details_button_msg-1')));
    await tester.pumpAndSettle();

    expect(find.text('type'), findsOneWidget);
    expect(find.text('push'), findsOneWidget);
    expect(find.text('delivery'), findsOneWidget);
    expect(find.text('captured'), findsOneWidget);
    expect(find.text('attribution.tm'), findsOneWidget);
    expect(find.text('tm-1'), findsOneWidget);
    expect(find.text(r'attribution.$flow'), findsOneWidget);
    expect(find.text('collapseId'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shows an unknown message with its raw type and JSON', (
    tester,
  ) async {
    final fake = _FakeInboxApi(
      messages: [
        _message(
          content: const UnknownContent(
            rawType: 'coupon',
            json: '{"code":"SAVE10"}',
          ),
        ),
      ],
    );
    await _pumpTab(tester, fake);

    // The envelope title is still the row.
    expect(find.text('Hello'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('inbox_details_button_msg-1')));
    await tester.pumpAndSettle();

    expect(find.text('unknown'), findsOneWidget);
    expect(find.text('content.rawType'), findsOneWidget);
    expect(find.text('coupon'), findsOneWidget);
    expect(find.text('content.json'), findsOneWidget);
    expect(find.text('{"code":"SAVE10"}'), findsOneWidget);
    // Push-only fields are not shown for content this version cannot read.
    expect(find.text('receivedAt'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shows details only when asked', (tester) async {
    final fake = _FakeInboxApi(
      messages: [
        _message(
          actions: [
            const InboxAction(
              id: 'a1',
              label: 'Shop',
              destination: InboxDestination(
                type: InboxDestinationType.openUrl,
                url: 'https://example.com',
              ),
            ),
          ],
          customData: {'k': 'v'},
        ),
      ],
    );
    await _pumpTab(tester, fake);

    expect(
      find.byKey(const ValueKey('inbox_message_details_msg-1')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('inbox_details_button_msg-1')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('inbox_message_details_msg-1')),
      findsOneWidget,
    );
    expect(find.text('deep_link app://product/1'), findsOneWidget);
    expect(find.text('a1'), findsNothing);
    expect(find.text('action 1 (a1)'), findsOneWidget);
    expect(find.text('Shop: open_url https://example.com'), findsOneWidget);
    expect(find.text('customData.k'), findsOneWidget);
    expect(find.text('v'), findsOneWidget);
    // Actions are shown, never run.
    expect(
      find.byKey(const ValueKey('inbox_details_button_msg-1')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('shows the empty state when nothing is stored', (tester) async {
    final fake = _FakeInboxApi();
    await _pumpTab(tester, fake);

    expect(find.byKey(const ValueKey('inbox_empty_label')), findsOneWidget);
    expect(find.text('End of inbox'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('shows an empty inbox, and asks to initialize, before initialize',
      (
    tester,
  ) async {
    final fake = _FakeInboxApi(isInitialized: false);
    await _pumpTab(tester, fake);

    // The SDK answers with an empty page rather than throwing, so the tab
    // reads it and explains why it is empty.
    expect(fake.fetchCalls, 1);
    expect(find.byKey(const ValueKey('inbox_error_label')), findsNothing);
    expect(find.textContaining('not initialized'), findsWidgets);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('shows the failure from the SDK', (tester) async {
    final fake = _FakeInboxApi(
      fetchError: const KlaviyoInboxException(
        'store failed',
        reason: KlaviyoInboxErrorReason.storageFailure,
      ),
    );
    await _pumpTab(tester, fake);

    expect(find.byKey(const ValueKey('inbox_error_label')), findsOneWidget);
    expect(find.textContaining('storageFailure'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('re-reads when the SDK reports a change', (tester) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);
    expect(fake.fetchCalls, 1);

    fake.emitChange();
    await tester.pumpAndSettle();

    expect(fake.fetchCalls, 2);
    // The change is counted and shown in diagnostics.
    await tester.tap(find.byKey(const ValueKey('inbox_diagnostics_toggle')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('inbox_change_signal_count_text')),
      findsOneWidget,
    );
    expect(find.text('1'), findsWidgets);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('a change during a refresh is read once that refresh ends', (
    tester,
  ) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);
    expect(fake.fetchCalls, 1);

    fake.fetchGate = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('inbox_refresh_button')));
    await tester.pump();
    expect(fake.fetchCalls, 2);

    fake.emitChange();
    await tester.pump();
    // Still the one refresh in flight: the signal is deferred, not dropped.
    expect(fake.fetchCalls, 2);

    final gate = fake.fetchGate!;
    fake.fetchGate = null;
    gate.complete();
    await tester.pumpAndSettle();

    expect(fake.fetchCalls, 3);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('a read that finishes after the tab closes does not throw', (
    tester,
  ) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    fake.fetchGate = Completer<void>();
    await tester.pumpWidget(MaterialApp(home: InboxTab(api: fake.build())));
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    fake.fetchGate!.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    await fake.close();
  });

  testWidgets('reads again when the app resumes', (tester) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);
    expect(fake.fetchCalls, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(fake.fetchCalls, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(fake.fetchCalls, 2);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('a read filter change re-reads with the new filter', (
    tester,
  ) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);

    await tester.tap(find.byKey(const ValueKey('inbox_read_filter_unread')));
    await tester.pumpAndSettle();

    expect(fake.fetchCalls, 2);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('page size stepper changes the page size', (tester) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);

    await tester.tap(find.byTooltip('Larger pages'));
    await tester.pumpAndSettle();

    expect(find.text('Page 6'), findsOneWidget);
    expect(fake.fetchCalls, 2);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('tapping a message records a click', (tester) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);

    await tester.tap(find.text('Hello'));
    await tester.pumpAndSettle();

    expect(fake.clickCalls, [('msg-1', null)]);
    expect(
      find.textContaining('Click on message msg-1 queued'),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('an action button records a click with its action ID', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final fake = _FakeInboxApi(
      messages: [
        _message(
          actions: [
            const InboxAction(
              id: 'a1',
              label: 'Shop',
              destination: InboxDestination(
                type: InboxDestinationType.openUrl,
                url: 'https://example.com',
              ),
            ),
          ],
        ),
      ],
    );
    fake.clickResult = false;
    await _pumpTab(tester, fake);

    await tester.tap(find.byKey(const ValueKey('inbox_details_button_msg-1')));
    await tester.pumpAndSettle();
    expect(find.bySemanticsIdentifier('inbox_action_a1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('inbox_action_a1')));
    await tester.pumpAndSettle();

    expect(fake.clickCalls, [('msg-1', 'a1')]);
    expect(find.textContaining('was not queued'), findsOneWidget);

    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  Future<void> openMenuItem(WidgetTester tester, String id) async {
    await tester.tap(find.byKey(const ValueKey('inbox_more_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(id)));
    await tester.pumpAndSettle();
  }

  testWidgets('the more menu changes messages by filter', (tester) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);

    await openMenuItem(tester, 'inbox_mark_all_read_button');
    await openMenuItem(tester, 'inbox_archive_all_button');
    await openMenuItem(tester, 'inbox_unarchive_all_button');

    expect(fake.bulkCalls, [
      (
        InboxMessageStateChange.read,
        InboxFilter.where(InboxReadFilter.unread, InboxArchiveFilter.active),
      ),
      (
        InboxMessageStateChange.archived,
        InboxFilter.where(InboxReadFilter.all, InboxArchiveFilter.active),
      ),
      (
        InboxMessageStateChange.unarchived,
        InboxFilter.where(InboxReadFilter.all, InboxArchiveFilter.archived),
      ),
    ]);
    expect(find.textContaining('3 changed'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('clear all asks first, then clears and shows the count', (
    tester,
  ) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);

    await openMenuItem(tester, 'inbox_clear_all_button');
    expect(
      find.text('Removes every message from this device.'),
      findsOneWidget,
    );
    await tester
        .tap(find.byKey(const ValueKey('inbox_clear_all_cancel_button')));
    await tester.pumpAndSettle();
    expect(fake.clearCalls, isEmpty);

    await openMenuItem(tester, 'inbox_clear_all_button');
    await tester.tap(
      find.byKey(const ValueKey('inbox_clear_all_confirm_button')),
    );
    await tester.pumpAndSettle();

    expect(fake.clearCalls, [null]);
    expect(find.textContaining('Cleared 3 messages'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('ticked messages are changed by ID', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fake = _FakeInboxApi(
      messages: [_message(), _message(id: 'msg-2'), _message(id: 'msg-3')],
    );
    await _pumpTab(tester, fake);

    expect(
      find.byKey(const ValueKey('inbox_mark_selected_read_button')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('inbox_select_toggle_msg-1')));
    await tester.tap(find.byKey(const ValueKey('inbox_select_toggle_msg-3')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('inbox_mark_selected_read_button')),
    );
    await tester.pumpAndSettle();

    expect(fake.idsCalls.single.$1, InboxMessageStateChange.read);
    expect(fake.idsCalls.single.$2, ['msg-1', 'msg-3']);
    expect(find.textContaining('2 of 2 selected changed'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('inbox_mark_selected_read_button')),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('a change signal keeps the result of a bulk change on screen', (
    tester,
  ) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);

    await openMenuItem(tester, 'inbox_clear_all_button');
    await tester.tap(
      find.byKey(const ValueKey('inbox_clear_all_confirm_button')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Cleared 3 messages'), findsOneWidget);

    final fetches = fake.fetchCalls;
    fake.emitChange();
    await tester.pumpAndSettle();

    expect(fake.fetchCalls, fetches + 1);
    expect(find.textContaining('Cleared 3 messages'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('the refresh button hides the last notice', (tester) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);

    await openMenuItem(tester, 'inbox_archive_all_button');
    expect(find.textContaining('3 changed'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('inbox_refresh_button')));
    await tester.pumpAndSettle();

    expect(find.textContaining('3 changed'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('a click during a bulk change does not drop its result', (
    tester,
  ) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);
    final fetches = fake.fetchCalls;

    fake.bulkGate = Completer<void>();
    await openMenuItem(tester, 'inbox_archive_all_button');
    await tester.tap(find.text('Hello'));
    await tester.pumpAndSettle();
    expect(fake.clickCalls, [('msg-1', null)]);

    fake.bulkGate!.complete();
    await tester.pumpAndSettle();

    expect(find.textContaining('3 changed'), findsOneWidget);
    expect(fake.fetchCalls, fetches + 1);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('a single change that finishes after a bulk change re-reads', (
    tester,
  ) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);
    final fetches = fake.fetchCalls;

    fake.stateGate = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('inbox_read_toggle_msg-1')));
    await tester.pump();
    final gate = fake.stateGate!;
    fake.stateGate = null;

    await openMenuItem(tester, 'inbox_archive_all_button');
    await tester.pumpAndSettle();
    expect(find.textContaining('3 changed'), findsOneWidget);
    expect(fake.fetchCalls, fetches + 1);

    gate.complete();
    await tester.pumpAndSettle();

    expect(fake.fetchCalls, fetches + 2);
    expect(find.textContaining('3 changed'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('a bulk change by ID unticks only the IDs it sent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fake = _FakeInboxApi(
      messages: [_message(), _message(id: 'msg-2')],
    );
    await _pumpTab(tester, fake);

    await tester.tap(find.byKey(const ValueKey('inbox_select_toggle_msg-1')));
    await tester.pumpAndSettle();
    fake.bulkGate = Completer<void>();
    await tester.tap(
      find.byKey(const ValueKey('inbox_mark_selected_read_button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('inbox_select_toggle_msg-2')));
    await tester.pumpAndSettle();

    fake.bulkGate!.complete();
    await tester.pumpAndSettle();

    expect(fake.idsCalls.single.$2, ['msg-1']);
    expect(find.textContaining('1 of 1 selected changed'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byType(Checkbox).at(0)).value, isFalse);
    expect(tester.widget<Checkbox>(find.byType(Checkbox).at(1)).value, isTrue);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('a re-read keeps ticked messages it does not show', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fake = _FakeInboxApi()
      ..pages = [
        [_message()],
        [_message(id: 'msg-2')],
      ];
    await _pumpTab(tester, fake);

    await tester.tap(find.byKey(const ValueKey('inbox_select_toggle_msg-1')));
    await tester.pumpAndSettle();
    fake.bulkGate = Completer<void>();
    await tester.tap(
      find.byKey(const ValueKey('inbox_mark_selected_read_button')),
    );
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('inbox_fetch_next_page_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('inbox_select_toggle_msg-2')));
    await tester.pumpAndSettle();

    fake.bulkGate!.complete();
    await tester.pumpAndSettle();

    expect(fake.idsCalls.single.$2, ['msg-1']);
    expect(find.text('Mark 1 selected read'), findsOneWidget);
    await tester
        .tap(find.byKey(const ValueKey('inbox_fetch_next_page_button')));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox).at(0)).value, isFalse);
    expect(tester.widget<Checkbox>(find.byType(Checkbox).at(1)).value, isTrue);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('a filter or types change unticks every message', (
    tester,
  ) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);

    for (final changeKey in [
      'inbox_read_filter_unread',
      'inbox_archive_filter_archived',
      'inbox_types_push_button',
    ]) {
      await tester.tap(find.byKey(const ValueKey('inbox_select_toggle_msg-1')));
      await tester.pumpAndSettle();
      expect(
        find.text('Mark 1 selected read'),
        findsOneWidget,
        reason: changeKey,
      );

      await tester.tap(find.byKey(ValueKey(changeKey)));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('inbox_mark_selected_read_button')),
        findsNothing,
        reason: changeKey,
      );
      expect(
        tester.widget<Checkbox>(find.byType(Checkbox).first).value,
        isFalse,
        reason: changeKey,
      );
    }

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('clear all unticks every message', (tester) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);

    await tester.tap(find.byKey(const ValueKey('inbox_select_toggle_msg-1')));
    await tester.pumpAndSettle();
    expect(find.text('Mark 1 selected read'), findsOneWidget);

    await openMenuItem(tester, 'inbox_clear_all_button');
    await tester.tap(
      find.byKey(const ValueKey('inbox_clear_all_confirm_button')),
    );
    await tester.pumpAndSettle();

    expect(fake.clearCalls, [null]);
    expect(
      find.byKey(const ValueKey('inbox_mark_selected_read_button')),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('expanding a second message collapses the first', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fake = _FakeInboxApi(
      messages: [_message(), _message(id: 'msg-2')],
    );
    await _pumpTab(tester, fake);

    await tester.tap(find.byKey(const ValueKey('inbox_details_button_msg-1')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('inbox_message_details_msg-1')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('inbox_details_button_msg-2')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('inbox_message_details_msg-1')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('inbox_message_details_msg-2')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('tapping inside the details does not record a click', (
    tester,
  ) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);

    await tester.tap(find.byKey(const ValueKey('inbox_details_button_msg-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('delivery'));
    await tester.pumpAndSettle();

    expect(fake.clickCalls, isEmpty);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('the types filter is passed to reads, counts and bulk calls', (
    tester,
  ) async {
    final fake = _FakeInboxApi(messages: [_message()]);
    await _pumpTab(tester, fake);
    expect(find.text('Types: all'), findsOneWidget);
    expect(fake.fetchTypes.last, isNull);

    await tester.tap(find.byKey(const ValueKey('inbox_types_push_button')));
    await tester.pumpAndSettle();
    expect(find.text('Types: push'), findsOneWidget);
    expect(fake.fetchTypes.last, {InboxMessageType.push});
    expect(fake.countTypes.last, {InboxMessageType.push});

    await openMenuItem(tester, 'inbox_archive_all_button');
    expect(fake.bulkCalls.single.$2.types, {InboxMessageType.push});

    await tester.tap(find.byKey(const ValueKey('inbox_types_unknown_button')));
    await tester.pumpAndSettle();
    expect(fake.fetchTypes.last, {InboxMessageType.unknown});

    await openMenuItem(tester, 'inbox_clear_all_button');
    expect(
      find.text('Removes every unknown message from this device.'),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('inbox_clear_all_confirm_button')),
    );
    await tester.pumpAndSettle();
    expect(fake.clearCalls, [
      {InboxMessageType.unknown},
    ]);

    await tester.tap(find.byKey(const ValueKey('inbox_types_all_button')));
    await tester.pumpAndSettle();
    expect(fake.fetchTypes.last, isNull);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('explains how to enable the inbox when it is unavailable', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final fake = _FakeInboxApi(
      fetchError: const KlaviyoInboxException(
        'inbox module absent',
        reason: KlaviyoInboxErrorReason.unavailable,
      ),
    );
    await _pumpTab(tester, fake);

    expect(
      find.bySemanticsIdentifier('inbox_unavailable_text'),
      findsOneWidget,
    );
    expect(find.textContaining('KLAVIYO_INCLUDE_INBOX=true'), findsOneWidget);
    expect(find.textContaining('klaviyoIncludeInbox=true'), findsOneWidget);
    expect(find.byKey(const ValueKey('inbox_error_label')), findsNothing);
    expect(find.byKey(const ValueKey('inbox_empty_label')), findsNothing);

    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });

  testWidgets('a slow unread count does not overwrite a newer one', (
    tester,
  ) async {
    final first = Completer<int>();
    final fake = _FakeInboxApi(messages: [_message()]);
    final api = fake.build();
    var calls = 0;
    final racing = InboxApi(
      isInitialized: api.isInitialized,
      fetchPage: api.fetchPage,
      fetchUnreadCount: ({Set<InboxMessageType>? types}) {
        calls++;
        return calls == 1 ? first.future : Future.value(7);
      },
      updateMessageState: api.updateMessageState,
      trackMessageClick: api.trackMessageClick,
      updateMessageStates: api.updateMessageStates,
      updateMessageStatesByIds: api.updateMessageStatesByIds,
      clearInbox: api.clearInbox,
      onInboxChanged: api.onInboxChanged,
    );
    await tester.pumpWidget(MaterialApp(home: InboxTab(api: racing)));
    await tester.pump();

    await tester.tap(find.byTooltip('Read the inbox again'));
    await tester.pumpAndSettle();
    expect(find.text('7'), findsOneWidget);

    first.complete(2);
    await tester.pumpAndSettle();
    expect(find.text('7'), findsOneWidget);
    expect(find.text('2'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await fake.close();
  });
}
