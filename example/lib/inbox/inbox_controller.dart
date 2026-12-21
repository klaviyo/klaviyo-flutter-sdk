import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

import 'inbox_api.dart';

/// The inbox call a fetching change is waiting on.
enum _Fetch { refresh, nextPage, filters }

/// Which message types the Inbox tab reads and changes.
enum InboxTypesSelection {
  all(null),
  push({InboxMessageType.push}),
  unknown({InboxMessageType.unknown});

  const InboxTypesSelection(this.types);

  /// The set passed to the SDK. Null means every type.
  final Set<InboxMessageType>? types;
}

/// Drives the Inbox tab from the public Flutter SDK API: `fetchInboxPage`,
/// `fetchInboxUnreadCount`, `updateInboxMessageState`,
/// `updateInboxMessageStates`, `updateInboxMessageStatesByIds`, `clearInbox`,
/// `trackInboxMessageClick` and `inboxChanged`.
///
/// It never reads the native store directly, and it never opens a deep link or
/// runs a message action: this is a validation screen, not a customer inbox.
class InboxController extends ChangeNotifier {
  InboxController({required InboxApi api}) : _api = api;

  static const int defaultPageSize = 5;

  /// The SDK clamps a page size to 1 through 100.
  static const int minPageSize = 1;
  static const int maxPageSize = 100;

  final InboxApi _api;
  StreamSubscription<void>? _changes;

  /// One entry per `fetchInboxPage` call, in the order fetched, so the screen
  /// can show where each page ends.
  List<List<InboxMessage>> _pages = const [];

  InboxReadFilter _readFilter = InboxReadFilter.all;
  InboxArchiveFilter _archiveFilter = InboxArchiveFilter.active;
  InboxTypesSelection _typesSelection = InboxTypesSelection.all;
  final Set<String> _selectedIds = {};
  int _pageSize = defaultPageSize;
  String? _nextCursor;
  bool _hasLoaded = false;
  bool _isLoading = false;
  bool _isRefreshing = false;

  /// A change signal arrived while a refresh was running, so one more refresh
  /// is owed when it completes.
  bool _refreshAgain = false;
  bool _disposed = false;
  String? _errorMessage;
  bool _isUnavailable = false;
  String? _stateNotice;
  int _unreadCount = 0;
  int _changeSignalCount = 0;
  DateTime? _lastChangeAt;

  /// Bumped by every fetch, so a fetch that finishes after a newer one started
  /// can be ignored.
  int _latestFetch = 0;
  int _latestStateRequest = 0;
  int _latestClickRequest = 0;
  int _latestCountFetch = 0;

  List<InboxMessage> get messages => _pages.expand((page) => page).toList();

  List<List<InboxMessage>> get pages => _pages;

  InboxReadFilter get readFilter => _readFilter;

  InboxArchiveFilter get archiveFilter => _archiveFilter;

  InboxTypesSelection get typesSelection => _typesSelection;

  /// IDs of the messages ticked for a bulk change by ID. Ticking, a bulk change
  /// by ID, a filter or types change, and clear all are the only things that
  /// change it; a re-read leaves it alone.
  Set<String> get selectedIds => Set.unmodifiable(_selectedIds);

  int get pageSize => _pageSize;

  bool get hasLoaded => _hasLoaded;

  bool get isLoading => _isLoading;

  bool get isRefreshing => _isRefreshing;

  String? get errorMessage => _errorMessage;

  /// The last read failed because the native Inbox module is not in this build.
  bool get isUnavailable => _isUnavailable;

  String? get stateNotice => _stateNotice;

  int get unreadCount => _unreadCount;

  int get changeSignalCount => _changeSignalCount;

  DateTime? get lastChangeAt => _lastChangeAt;

  bool get hasNextPage => _nextCursor != null;

  int get pagesLoaded => _pages.length;

  bool get isEmpty => _pages.isEmpty || messages.isEmpty;

  /// Reads the first page and the unread count, then follows the SDK's change
  /// signal. Call once, when the tab opens.
  Future<void> start() async {
    _changes ??= _api.onInboxChanged().listen((_) {
      _changeSignalCount += 1;
      _lastChangeAt = DateTime.now();
      // The signal carries no data, so re-read what is on screen. A signal
      // during a refresh is deferred until that refresh completes: the running
      // one may already have read past the change.
      if (_isRefreshing) {
        _refreshAgain = true;
      } else {
        refresh();
      }
    });
    await refresh();
  }

  /// Stops following the change signal. Call when the tab closes.
  Future<void> stop() async {
    await _changes?.cancel();
    _changes = null;
  }

  /// Reads the first page and the unread count again, for pull-to-refresh.
  ///
  /// [isRefreshing] holds until both a refresh and a next-page fetch have
  /// returned, so the spinner covers the whole read.
  Future<void> refresh() {
    _isRefreshing = true;
    return Future.wait([
      _fetchFirstPage(),
      _fetchUnreadCount(),
    ]).whenComplete(() {
      _isRefreshing = false;
      if (_refreshAgain && !_disposed) {
        _refreshAgain = false;
        refresh();
      }
    });
  }

  /// Fetches the first page, replacing every page on screen.
  Future<void> loadFirstPage() => _fetchFirstPage();

  /// Appends the next page, when there is one.
  Future<void> loadNextPage() async {
    final cursor = _nextCursor;
    if (cursor == null || _isLoading) return;
    await _fetchPage(cursor: cursor, replacing: false, kind: _Fetch.nextPage);
  }

  /// Changes what the pages are made of, unticks every message, then reads the
  /// first page again.
  ///
  /// A cursor only continues the query it came from, so the walk restarts from
  /// the first page rather than continuing with the new filters.
  Future<void> setReadFilter(InboxReadFilter filter) {
    if (filter == _readFilter) return Future<void>.value();
    _readFilter = filter;
    _selectedIds.clear();
    return _fetchFirstPage();
  }

  /// Changes what the pages are made of, unticks every message, then reads the
  /// first page again.
  Future<void> setArchiveFilter(InboxArchiveFilter filter) {
    if (filter == _archiveFilter) return Future<void>.value();
    _archiveFilter = filter;
    _selectedIds.clear();
    return _fetchFirstPage();
  }

  /// Changes which message types are read and changed, unticks every message,
  /// then reads the first page again.
  Future<void> setTypesSelection(InboxTypesSelection selection) {
    if (selection == _typesSelection) return Future<void>.value();
    _typesSelection = selection;
    _selectedIds.clear();
    return Future.wait([_fetchFirstPage(), _fetchUnreadCount()]);
  }

  /// Changes the page size, then reads the first page again.
  Future<void> setPageSize(int size) {
    final clamped = size.clamp(minPageSize, maxPageSize);
    if (clamped == _pageSize) return Future<void>.value();
    _pageSize = clamped;
    return _fetchFirstPage();
  }

  /// Applies [state] to one message, then re-reads so the list shows what the
  /// SDK stored. A message the device does not have reports a notice instead.
  Future<void> setMessageState(String id, InboxMessageStateChange state) async {
    final request = ++_latestStateRequest;
    String? notice;
    try {
      final existed = await _api.updateMessageState(id, state);
      if (!existed) {
        notice = 'Message $id is not on this device, so its state was not '
            'changed. Retention may have removed it.';
      }
    } catch (error) {
      notice = 'Failed: ${describe(error)}';
    }
    if (_disposed) return;
    if (request == _latestStateRequest) {
      _stateNotice = notice;
      notifyListeners();
    }
    await Future.wait([_fetchFirstPage(), _fetchUnreadCount()]);
  }

  /// Records a click on a message, or on its action [actionId], and shows
  /// whether the SDK queued it. A click has its own request counter, so it
  /// cannot cancel the notice or the re-read of a state change still running;
  /// a state change that finishes later replaces the click's notice.
  Future<void> trackClick(String id, {String? actionId}) async {
    final request = ++_latestClickRequest;
    final target = actionId == null ? 'message $id' : 'action $actionId of $id';
    String notice;
    try {
      final queued = await _api.trackMessageClick(id, actionId: actionId);
      notice = queued
          ? 'Click on $target queued.'
          : 'Click on $target was not queued: this device has no such '
              'message or action.';
    } catch (error) {
      notice = 'Failed: ${describe(error)}';
    }
    if (request != _latestClickRequest || _disposed) return;
    _stateNotice = notice;
    notifyListeners();
  }

  /// Hides the notice, for a read the user asked for.
  void dismissNotice() {
    if (_stateNotice == null) return;
    _stateNotice = null;
    notifyListeners();
  }

  /// Puts every message matching the read and archive filters, and the types
  /// selection, into [state], then re-reads.
  Future<void> setStatesWhere(
    InboxMessageStateChange state,
    InboxReadFilter read,
    InboxArchiveFilter archive,
  ) async {
    final selection = _typesSelection;
    final filter = InboxFilter.where(read, archive, types: selection.types);
    await _runWithNotice(
      () async {
        final count = await _api.updateMessageStates(state, filter);
        return '${state.name}: $count changed (types ${selection.name}).';
      },
      refetch: true,
    );
  }

  /// Puts the ticked messages into [state], then unticks the ones it sent and
  /// re-reads.
  Future<void> setSelectedStates(InboxMessageStateChange state) async {
    final ids = _selectedIds.toList();
    await _runWithNotice(
      () async {
        final count = await _api.updateMessageStatesByIds(state, ids);
        _selectedIds.removeAll(ids);
        return '${state.name}: $count of ${ids.length} selected changed.';
      },
      refetch: true,
    );
  }

  /// Removes every message of the types selection, unticks every message, then
  /// re-reads.
  Future<void> clearAll() async {
    final selection = _typesSelection;
    await _runWithNotice(
      () async {
        final count = await _api.clearInbox(types: selection.types);
        _selectedIds.clear();
        return 'Cleared $count ${count == 1 ? 'message' : 'messages'} '
            '(types ${selection.name}).';
      },
      refetch: true,
    );
  }

  /// Ticks or unticks a message for a bulk change by ID.
  void toggleSelected(String id) {
    if (!_selectedIds.remove(id)) _selectedIds.add(id);
    notifyListeners();
  }

  Future<void> _runWithNotice(
    Future<String> Function() action, {
    bool refetch = false,
  }) async {
    final request = ++_latestStateRequest;
    String notice;
    try {
      notice = await action();
    } catch (error) {
      notice = 'Failed: ${describe(error)}';
    }
    if (_disposed) return;
    if (request == _latestStateRequest) {
      _stateNotice = notice;
      notifyListeners();
    }
    if (refetch) await Future.wait([_fetchFirstPage(), _fetchUnreadCount()]);
  }

  /// A failed state change is shown where successful ones are.
  Future<void> showStateNotice(String notice) async {
    _stateNotice = notice;
    notifyListeners();
  }

  Future<void> _fetchFirstPage() =>
      _fetchPage(cursor: null, replacing: true, kind: _Fetch.refresh);

  Future<void> _fetchPage({
    required String? cursor,
    required bool replacing,
    required _Fetch kind,
  }) async {
    final request = ++_latestFetch;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final page = await _api.fetchPage(
        pageSize: _pageSize,
        cursor: cursor,
        readFilter: _readFilter,
        archiveFilter: _archiveFilter,
        types: _typesSelection.types,
      );
      if (request != _latestFetch) return;
      _pages = replacing ? [page.messages] : [..._pages, page.messages];
      _nextCursor = page.nextCursor;
      _hasLoaded = true;
      _isUnavailable = false;
    } catch (error) {
      if (request != _latestFetch) return;
      // Attempted, so the screen shows the failure rather than a spinner that
      // never ends. A later refresh can still succeed.
      _hasLoaded = true;
      _errorMessage = describe(error);
      _isUnavailable = error is KlaviyoInboxException &&
          error.reason == KlaviyoInboxErrorReason.unavailable;
      // An invalid cursor cannot be retried: the walk has to start over.
      if (error is KlaviyoInboxException &&
          error.reason == KlaviyoInboxErrorReason.invalidCursor) {
        _nextCursor = null;
      }
    } finally {
      if (request == _latestFetch) {
        _isLoading = false;
        notifyListeners();
      }
    }

    // A refresh reads the count too; a next page or filter change does not
    // change it, but is cheap and keeps the badge honest.
    if (kind == _Fetch.nextPage || kind == _Fetch.filters) {
      await _fetchUnreadCount();
    }
  }

  Future<void> _fetchUnreadCount() async {
    final request = ++_latestCountFetch;
    try {
      final count = await _api.fetchUnreadCount(types: _typesSelection.types);
      if (request != _latestCountFetch || count == _unreadCount) return;
      _unreadCount = count;
      notifyListeners();
    } on KlaviyoException {
      // The count is cosmetic next to the list, which already reports any
      // inbox failure, so a failed count is not surfaced separately.
    }
  }

  /// A short, portable description of an inbox failure.
  static String describe(Object error) {
    if (error is KlaviyoInboxException) {
      return '${error.reason.name}: ${error.message}';
    }
    if (error is KlaviyoException) return error.message;
    return error.toString();
  }

  /// A read or update still in flight when the tab closes completes after
  /// dispose; notifying then would assert, so it is dropped.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _changes?.cancel();
    super.dispose();
  }
}
