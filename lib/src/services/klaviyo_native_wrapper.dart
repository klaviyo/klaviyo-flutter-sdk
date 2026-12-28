import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:meta/meta.dart';
import '../models/klaviyo_profile.dart';
import '../models/klaviyo_event.dart';
import '../models/klaviyo_subscription.dart';
import '../models/geofence.dart';
import '../models/form_lifecycle_event.dart';
import '../models/inbox_content.dart';
import '../models/inbox_filter.dart';
import '../models/inbox_filters.dart';
import '../models/inbox_message_state_change.dart';
import '../models/inbox_page.dart';
import '../exceptions/klaviyo_exception.dart';
import '../utils/buffered_broadcast_stream_controller.dart';
import '../utils/channel_value_sanitizer.dart';
import '../utils/profile_payload.dart';
import 'package:logging/logging.dart';

const _maxBufferedPushEvents = 50;

@Deprecated(
  'Use KlaviyoSDK instead; this class becomes internal. Will be removed in 1.0.',
)
class KlaviyoNativeWrapper {
  static const MethodChannel _channel = MethodChannel('klaviyo_sdk');
  static const EventChannel _eventChannel = EventChannel('klaviyo_events');

  static final KlaviyoNativeWrapper _instance =
      KlaviyoNativeWrapper._internal();

  factory KlaviyoNativeWrapper() => _instance;

  KlaviyoNativeWrapper._internal();

  final Logger _logger = Logger('KlaviyoSDK');
  bool _isInitialized = false;
  StreamSubscription<dynamic>? _eventSubscription;
  Completer<void>? _eventListenerReady;
  String? _eventListenerEpoch;
  int _formsEpoch = 0;
  final String _formsEpochPrefix =
      '${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 32)}';
  String get _formsRegistrationEpoch => '$_formsEpochPrefix-$_formsEpoch';
  bool _formsRegistered = false;
  void Function()? _onFormsFailure;
  String? _apiKey;

  // Stream controllers for native events – buffer events that arrive
  // before any listener subscribes, then flush on first subscription.
  // The pending push open and the pending push action take one slot each.
  final _pushNotificationController =
      BufferedBroadcastStreamController<Map<String, dynamic>>(
    holdKey: (event) => event['type'] == 'push_notification_opened'
        ? 'push_notification_opened'
        : null,
  );
  final _formEventController =
      BufferedBroadcastStreamController<Map<String, dynamic>>();
  final _authTokenRequestController =
      BufferedBroadcastStreamController<Map<String, dynamic>>();
  final _pushActionController =
      BufferedBroadcastStreamController<Map<String, dynamic>>(
    holdKey: (_) => 'push_action',
  );
  final _pushTokenController =
      BufferedBroadcastStreamController<Map<String, dynamic>>(
    maxBuffered: _maxBufferedPushEvents,
  );
  final _pushOpenedController =
      BufferedBroadcastStreamController<Map<String, dynamic>>(
    holdKey: (_) => 'push_notification_opened',
  );
  final _pushDataController =
      BufferedBroadcastStreamController<Map<String, dynamic>>(
    maxBuffered: _maxBufferedPushEvents,
  );

  // Invalidation is a payload-free "the inbox may have changed" signal, so a
  // burst of native changes collapses into one re-read on the Dart side.
  final _inboxChangedController = BufferedBroadcastStreamController<void>(
    coalesce: true,
  );

  // Getters for streams

  /// Push token, token error, silent push and push opened events.
  ///
  /// A `push_notification_opened` event that arrives while no listener is
  /// subscribed is buffered; only the most recent one is kept. The first
  /// subscriber receives it once, then the buffer is cleared, so later
  /// subscribers don't receive it. Use [getInitialPushNotification] to read
  /// the tap that launched the app at any time.
  Stream<Map<String, dynamic>> get onPushNotification =>
      _pushNotificationController.stream;

  Stream<Map<String, dynamic>> get onFormEvent => _formEventController.stream;

  /// Stream of native `auth_token_requested` events. Each event carries a
  /// correlation `id` under its `data` field; the Dart side responds via
  /// [respondToAuthTokenRequest]. This is internal bridge plumbing, not a
  /// user-facing stream — host apps drive auth tokens via [KlaviyoSDK].
  @internal
  Stream<Map<String, dynamic>> get onAuthTokenRequested =>
      _authTokenRequestController.stream;

  /// Raw push-action events (`push_open_web_url`,
  /// `push_action_button_tapped`). Kept on a dedicated stream so they do not
  /// surface on [onPushNotification]; see [KlaviyoSDK.onPushAction] for the
  /// typed view.
  ///
  /// A push action that arrives while no listener is subscribed is buffered;
  /// only the most recent one is kept, and each new push open clears it. The
  /// first subscriber receives it once, then the buffer is cleared, so later
  /// subscribers don't receive it.
  Stream<Map<String, dynamic>> get onPushActionEvent =>
      _pushActionController.stream;

  /// Stream of payload-free inbox invalidation signals.
  ///
  /// The native SDKs post one when a push was captured, a message's state
  /// changed, or messages were cleared. It carries no data: re-fetch whatever
  /// is on screen. This is best-effort, not durable delivery — see
  /// [KlaviyoSDK.inboxChanged] for what a consumer must also do.
  Stream<void> get onInboxChanged => _inboxChangedController.stream;

  /// Raw `push_token_received` and `push_token_error` events backing
  /// [KlaviyoSDK.onPushToken]. Events that arrive before any listener
  /// subscribes go to the first subscriber.
  @internal
  Stream<Map<String, dynamic>> get onPushTokenEvent =>
      _pushTokenController.stream;

  /// Raw `push_notification_opened` events backing [KlaviyoSDK.onPushOpened].
  ///
  /// An open that arrives before any listener subscribes is held; only the
  /// most recent one is kept. The first subscriber receives it once, then the
  /// hold clears, so later subscribers don't receive it. Use
  /// [getInitialPushNotification] to read the tap that launched the app.
  @internal
  Stream<Map<String, dynamic>> get onPushOpenedEvent =>
      _pushOpenedController.stream;

  /// Raw `silent_push_received` events backing [KlaviyoSDK.onPushData].
  /// Events that arrive before any listener subscribes go to the first
  /// subscriber.
  @internal
  Stream<Map<String, dynamic>> get onPushDataEvent =>
      _pushDataController.stream;

  /// Initialize the native SDK wrapper
  Future<void> initialize({required String apiKey}) async {
    try {
      _attachEventListener();

      // Always forward to native — allows re-initialization with a new API key
      await _channel.invokeMethod('initialize', {'apiKey': apiKey});

      _apiKey = apiKey;
      _isInitialized = true;
    } catch (e) {
      throw KlaviyoException('Failed to initialize native SDK: $e');
    }
  }

  /// Set user profile using native SDK
  Future<void> setProfile(KlaviyoProfile profile) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('setProfile', {
        'profile': resolveProfilePayload(profile.toJson()),
      });
    } catch (e) {
      throw KlaviyoException('Failed to set profile: $e');
    }
  }

  /// Set user email using native SDK
  Future<void> setEmail(String email) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('setEmail', {'email': email});
    } catch (e) {
      throw KlaviyoException('Failed to set email: $e');
    }
  }

  /// Set user phone number using native SDK
  Future<void> setPhoneNumber(String phoneNumber) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('setPhoneNumber', {
        'phoneNumber': phoneNumber,
      });
    } catch (e) {
      throw KlaviyoException('Failed to set phone number: $e');
    }
  }

  /// Set external ID using native SDK
  Future<void> setExternalId(String externalId) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('setExternalId', {'externalId': externalId});
    } catch (e) {
      throw KlaviyoException('Failed to set external ID: $e');
    }
  }

  /// Get the email of the currently tracked profile from native SDK
  Future<String?> getEmail() async {
    _ensureInitialized();

    try {
      final result = await _channel.invokeMethod<String>('getEmail');
      return result;
    } catch (e) {
      throw KlaviyoException('Failed to get email: $e');
    }
  }

  /// Get the phone number of the currently tracked profile from native SDK
  Future<String?> getPhoneNumber() async {
    _ensureInitialized();

    try {
      final result = await _channel.invokeMethod<String>('getPhoneNumber');
      return result;
    } catch (e) {
      throw KlaviyoException('Failed to get phone number: $e');
    }
  }

  /// Get the external ID of the currently tracked profile from native SDK
  Future<String?> getExternalId() async {
    _ensureInitialized();

    try {
      final result = await _channel.invokeMethod<String>('getExternalId');
      return result;
    } catch (e) {
      throw KlaviyoException('Failed to get external ID: $e');
    }
  }

  /// Set profile properties using native SDK
  Future<void> setProfileProperties(Map<String, dynamic> properties) async {
    _ensureInitialized();

    try {
      final update = splitProfileProperties(properties);
      final email = update.identifiers[ProfileIdentifierKey.email];
      final phoneNumber = update.identifiers[ProfileIdentifierKey.phoneNumber];
      final externalId = update.identifiers[ProfileIdentifierKey.externalId];
      if (email != null) {
        await _channel.invokeMethod('setEmail', {'email': email});
      }
      if (phoneNumber != null) {
        await _channel.invokeMethod('setPhoneNumber', {
          'phoneNumber': phoneNumber,
        });
      }
      if (externalId != null) {
        await _channel.invokeMethod('setExternalId', {
          'externalId': externalId,
        });
      }
      if (update.properties.isNotEmpty) {
        await _channel.invokeMethod('setProfileProperties', {
          'properties': update.properties,
        });
      }
    } catch (e) {
      throw KlaviyoException('Failed to set profile properties: $e');
    }
  }

  /// Track event using native SDK
  Future<void> trackEvent(KlaviyoEvent event) async {
    _ensureInitialized();

    try {
      final eventJson = event.toJson();
      final properties = eventJson['properties'];
      if (properties is Map<String, dynamic>) {
        eventJson['properties'] =
            sanitizeChannelProperties(properties, source: 'createEvent');
      }
      await _channel.invokeMethod('trackEvent', {'event': eventJson});
    } catch (e) {
      throw KlaviyoException('Failed to track event: $e');
    }
  }

  /// Create a subscription using native SDK
  Future<void> createSubscription(KlaviyoSubscription subscription) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('createSubscription', {
        'subscription': subscription.toJson(),
      });
    } catch (e) {
      throw KlaviyoException('Failed to create subscription: $e');
    }
  }

  /// Track simple event using native SDK
  Future<void> track(
    String eventName, [
    Map<String, dynamic>? properties,
  ]) async {
    final event = KlaviyoEvent.custom(
      metric: eventName,
      properties: properties,
    );
    await trackEvent(event);
  }

  /// Register for push notifications using native SDK
  ///
  /// On iOS, this triggers APNs registration.
  /// On Android, this fetches the FCM token and registers it with Klaviyo.
  ///
  /// Both platforms emit the token via the event channel as a
  /// `push_token_received` event.
  Future<void> registerForPushNotifications() async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('registerForPushNotifications');
    } catch (e) {
      throw KlaviyoException('Failed to register for push notifications: $e');
    }
  }

  /// Set push token using native SDK
  Future<void> setPushToken(String token) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('setPushToken', {'token': token});
    } catch (e) {
      throw KlaviyoException('Failed to set push token: $e');
    }
  }

  /// Get push token from native SDK
  /// Returns the raw token string or null if no token is available
  Future<String?> getPushToken() async {
    _ensureInitialized();

    try {
      final result = await _channel.invokeMethod<String>('getPushToken');
      return result;
    } catch (e) {
      throw KlaviyoException('Failed to get push token: $e');
    }
  }

  /// The push notification tap that launched or relaunched the app from a
  /// killed state, or `null` if the app wasn't launched by a push tap.
  ///
  /// The map has the same shape as the `push_notification_opened` event on
  /// [onPushNotification]. The same value is returned on every call for the
  /// life of the process, whether or not a stream subscriber already received
  /// that event. Taps while the app is running never set it, and
  /// [resetProfile] clears it.
  ///
  /// Callable before initialize().
  Future<Map<String, dynamic>?> getInitialPushNotification() async {
    try {
      final result = await _channel.invokeMethod<Object?>(
        'getInitialPushNotification',
      );
      return result == null ? null : _deepConvertMap(result);
    } catch (e) {
      throw KlaviyoException('Failed to get initial push notification: $e');
    }
  }

  /// Register for in-app forms using native SDK
  Future<void> registerForInAppForms({
    Map<String, dynamic>? configuration,
    void Function()? onFailure,
  }) async {
    _ensureInitialized();
    _onFormsFailure = onFailure;
    if (!_formsRegistered) {
      _formsRegistered = true;
      _formsEpoch++;
    }
    final epoch = _formsRegistrationEpoch;
    try {
      _attachEventListener();
      await _eventListenerReady!.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          final error =
              TimeoutException('Native event listener did not attach');
          _endEventListener(error);
          throw error;
        },
      );
      if (!_formsRegistered || epoch != _formsRegistrationEpoch) {
        throw const KlaviyoException('Forms registration was cancelled');
      }
      await _channel.invokeMethod('registerForInAppForms', {
        'configuration': configuration,
        'formsEpoch': epoch,
        'listenerEpoch': _eventListenerEpoch,
      });
    } catch (e) {
      throw KlaviyoException('Failed to register for in-app forms: $e');
    }
  }

  /// Start a forms preview session in the native SDK
  Future<void> startFormsPreview(String token) async {
    _ensureInitialized();
    try {
      await _channel.invokeMethod('startFormsPreview', {'token': token});
    } catch (e) {
      throw const KlaviyoException('Failed to start the forms preview');
    }
  }

  /// Start a forms preview from a deep link in the native SDK.
  ///
  /// Never throws and has no initialize guard — the native SDKs hold a
  /// preview token until forms register, so this must work for cold-start
  /// links. Returns false on any failure.
  Future<bool> handleFormsPreviewLink(String url) async {
    try {
      return await _channel.invokeMethod<bool>('handleFormsPreviewLink', {
            'url': url,
          }) ??
          false;
    } catch (e) {
      _logger.warning('Failed to handle the forms preview link: $e');
      return false;
    }
  }

  /// End the forms preview session in the native SDK
  Future<void> endFormsPreview() async {
    _ensureInitialized();
    try {
      await _channel.invokeMethod('endFormsPreview');
    } catch (e) {
      throw KlaviyoException('Failed to end the forms preview: $e');
    }
  }

  /// Request manual form opening using the native SDK.
  Future<void> openForm(String formId) async {
    _ensureInitialized();
    try {
      await _channel.invokeMethod('openForm', {'formId': formId});
    } catch (e) {
      throw KlaviyoException('Failed to request form opening: $e');
    }
  }

  /// Unregister from in-app forms using native SDK
  Future<void> unregisterFromInAppForms() async {
    _ensureInitialized();
    _clearFormsRegistration();
    try {
      await _channel.invokeMethod('unregisterFromInAppForms');
    } catch (e) {
      throw KlaviyoException('Failed to unregister from in-app forms: $e');
    }
  }

  /// Register a wrapper-owned auth token provider with the native SDK.
  ///
  /// After this call the native SDK may emit `auth_token_requested` events
  /// (see [onAuthTokenRequested]) whenever it needs a token; the Dart side
  /// responds via [respondToAuthTokenRequest].
  @internal
  Future<void> registerAuthTokenProvider() async {
    _ensureInitialized();
    try {
      await _channel.invokeMethod('registerAuthTokenProvider');
    } catch (e) {
      throw KlaviyoException('Failed to register auth token provider: $e');
    }
  }

  /// Detach the wrapper-owned auth token provider from the native SDK.
  ///
  /// Forwards to the native SDK's `unregisterAuthTokenProvider()`, which clears
  /// the provider reference and tears down its token state; the native side
  /// also drains any requests still awaiting a Dart response.
  @internal
  Future<void> unregisterAuthTokenProvider() async {
    _ensureInitialized();
    try {
      await _channel.invokeMethod('unregisterAuthTokenProvider');
    } catch (e) {
      throw KlaviyoException('Failed to unregister auth token provider: $e');
    }
  }

  /// Send the outcome of a host provider invocation back to native, correlated
  /// by [id]. Provide [jwt] on success, or [error] plus [isConnectivityError]
  /// on failure. The token is never logged on the Dart side.
  @internal
  Future<void> respondToAuthTokenRequest(
    String id, {
    String? jwt,
    String? error,
    bool isConnectivityError = false,
  }) async {
    _ensureInitialized();
    try {
      await _channel.invokeMethod('respondToAuthTokenRequest', {
        'id': id,
        'jwt': jwt,
        'error': error,
        'isConnectivityError': isConnectivityError,
      });
    } catch (e) {
      throw KlaviyoException('Failed to respond to auth token request: $e');
    }
  }

  /// Register for geofencing using native SDK
  Future<void> registerGeofencing() async {
    _ensureInitialized();
    try {
      await _channel.invokeMethod('registerGeofencing');
    } catch (e) {
      throw KlaviyoException('Failed to register for geofencing: $e');
    }
  }

  /// Unregister from geofencing using native SDK
  Future<void> unregisterGeofencing() async {
    _ensureInitialized();
    try {
      await _channel.invokeMethod('unregisterGeofencing');
    } catch (e) {
      throw KlaviyoException('Failed to unregister from geofencing: $e');
    }
  }

  /// Get currently monitored geofences from native SDK
  ///
  /// **This is for internal use only and should not be used in production applications.**
  ///
  /// This method is provided for demonstration and debugging purposes only.
  @internal
  Future<List<Geofence>> getCurrentGeofences() async {
    _ensureInitialized();
    try {
      final result = await _channel.invokeMethod('getCurrentGeofences');
      final List<dynamic> geofencesJson = result['geofences'];
      return geofencesJson
          .map((json) => Geofence.fromJson(Map<String, dynamic>.from(json)))
          .toList();
    } catch (e) {
      throw KlaviyoException('Failed to get current geofences: $e');
    }
  }

  // ============================================================================
  // Mobile Inbox
  // ============================================================================

  /// Fetch one page of inbox messages, newest first.
  ///
  /// [pageSize] is clamped by the native SDKs to 1..100 (default 20); this
  /// layer forwards it unclamped so the clamp lives in one place. [cursor] is
  /// an opaque token from a previous [InboxPage.nextCursor] and is never parsed
  /// here.
  ///
  /// [readFilter] and [archiveFilter] narrow which messages the page holds.
  /// They are forwarded verbatim; the native SDKs own their defaults and the
  /// validation that a cursor's filters and [types] match the query's.
  ///
  /// [types] limits the page to those message types. Null, which is omitted
  /// from the call, means every type; an empty set matches nothing.
  ///
  /// Throws [KlaviyoInboxException] on a native inbox failure.
  Future<InboxPage> fetchInboxPage({
    required int pageSize,
    String? cursor,
    required InboxReadFilter readFilter,
    required InboxArchiveFilter archiveFilter,
    Set<InboxMessageType>? types,
  }) async {
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'fetchInboxPage',
        {
          'pageSize': pageSize,
          'cursor': cursor,
          'readFilter': readFilter.wireValue,
          'archiveFilter': archiveFilter.wireValue,
          if (types != null)
            'types': types.map((type) => type.wireValue).toList(),
        },
      );
      if (result == null) {
        throw const KlaviyoInboxException(
          'Native layer returned no inbox page',
          reason: KlaviyoInboxErrorReason.storageFailure,
        );
      }
      return InboxPage.fromMap(Map<String, dynamic>.from(result));
    } on PlatformException catch (e, stackTrace) {
      throw _inboxException(e, stackTrace);
    } on MissingPluginException catch (e, stackTrace) {
      throw _inboxUnavailable(e, stackTrace);
    }
  }

  /// Count the current company's messages that are unread and not archived,
  /// limited to [types] when given. Null counts every type.
  Future<int> fetchInboxUnreadCount({Set<InboxMessageType>? types}) async {
    try {
      final result = await _channel.invokeMethod<int>(
        'fetchInboxUnreadCount',
        _typesArguments(types),
      );
      return result ?? 0;
    } on PlatformException catch (e, stackTrace) {
      throw _inboxException(e, stackTrace);
    } on MissingPluginException catch (e, stackTrace) {
      throw _inboxUnavailable(e, stackTrace);
    }
  }

  /// Apply [state] to the message identified by [messageId].
  ///
  /// Returns whether this device has that message, whether or not the change
  /// altered it. Applying a state a message already reflects is idempotent.
  Future<bool> updateInboxMessageState(
    String messageId,
    InboxMessageStateChange state,
  ) async {
    try {
      final result = await _channel.invokeMethod<bool>(
        'updateInboxMessageState',
        {'messageId': messageId, 'state': state.wireValue},
      );
      return result ?? false;
    } on PlatformException catch (e, stackTrace) {
      throw _inboxException(e, stackTrace);
    } on MissingPluginException catch (e, stackTrace) {
      throw _inboxUnavailable(e, stackTrace);
    }
  }

  /// Report a click on the message [messageId], or on its button [actionId].
  ///
  /// Returns whether the click was queued, which it is not when this device has
  /// no such message or button. A click never changes the message's state.
  Future<bool> trackInboxMessageClick(
    String messageId, {
    String? actionId,
    Map<String, Object>? properties,
  }) async {
    if (messageId.trim().isEmpty) {
      throw ArgumentError.value(
        messageId,
        'messageId',
        'must be a non-empty string',
      );
    }
    if (actionId != null && actionId.trim().isEmpty) {
      throw ArgumentError.value(
        actionId,
        'actionId',
        'must be a non-empty string when provided',
      );
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'trackInboxMessageClick',
        {
          'messageId': messageId,
          if (actionId != null) 'actionId': actionId,
          if (properties != null)
            'properties': sanitizeChannelProperties(
              properties,
              source: 'trackInboxMessageClick',
            ),
        },
      );
      return result ?? false;
    } on PlatformException catch (e, stackTrace) {
      throw _inboxException(e, stackTrace);
    } on MissingPluginException catch (e, stackTrace) {
      throw _inboxUnavailable(e, stackTrace);
    }
  }

  /// Put every message that matches [filter] into [state], returning how many
  /// changed.
  ///
  /// The bulk form of [updateInboxMessageState]. Native applies it to the
  /// current company's messages in one change.
  Future<int> updateInboxMessageStates(
    InboxMessageStateChange state,
    InboxFilter filter,
  ) async {
    try {
      final result = await _channel.invokeMethod<int>(
        'updateInboxMessageStates',
        {'state': state.wireValue, 'filter': filter.toMap()},
      );
      return result ?? 0;
    } on PlatformException catch (e, stackTrace) {
      throw _inboxException(e, stackTrace);
    } on MissingPluginException catch (e, stackTrace) {
      throw _inboxUnavailable(e, stackTrace);
    }
  }

  /// Put the messages with [messageIds] into [state], returning how many
  /// changed.
  ///
  /// Native ignores IDs it has no message for and counts a repeated ID once.
  Future<int> updateInboxMessageStatesByIds(
    InboxMessageStateChange state,
    List<String> messageIds,
  ) async {
    try {
      final result = await _channel.invokeMethod<int>(
        'updateInboxMessageStatesByIds',
        {'state': state.wireValue, 'messageIds': messageIds},
      );
      return result ?? 0;
    } on PlatformException catch (e, stackTrace) {
      throw _inboxException(e, stackTrace);
    } on MissingPluginException catch (e, stackTrace) {
      throw _inboxUnavailable(e, stackTrace);
    }
  }

  /// Remove every message this device has for the current company, returning
  /// how many were removed. Only messages of [types] are removed when given;
  /// null removes every type.
  Future<int> clearInbox({Set<InboxMessageType>? types}) async {
    try {
      final result = await _channel.invokeMethod<int>(
        'clearInbox',
        _typesArguments(types),
      );
      return result ?? 0;
    } on PlatformException catch (e, stackTrace) {
      throw _inboxException(e, stackTrace);
    } on MissingPluginException catch (e, stackTrace) {
      throw _inboxUnavailable(e, stackTrace);
    }
  }

  /// The arguments of a call whose only argument is [types]: null when [types]
  /// is null, which means every type.
  Map<String, Object?>? _typesArguments(Set<InboxMessageType>? types) =>
      types == null
          ? null
          : {'types': types.map((type) => type.wireValue).toList()};

  /// Maps a native inbox failure to a typed [KlaviyoInboxException].
  /// A native plugin that does not implement an inbox method answers with
  /// `notImplemented`, which Flutter raises as [MissingPluginException] rather
  /// than a [PlatformException]. Report it as the documented unavailable state.
  KlaviyoInboxException _inboxUnavailable(
    MissingPluginException error,
    StackTrace stackTrace,
  ) {
    return _inboxException(
      PlatformException(code: 'INBOX_UNAVAILABLE', message: error.message),
      stackTrace,
    );
  }

  KlaviyoInboxException _inboxException(
    PlatformException error,
    StackTrace stackTrace,
  ) {
    final exception = KlaviyoInboxException.fromPlatformError(
      code: error.code,
      message: error.message,
      originalError: error,
      stackTrace: stackTrace,
    );
    _logger.warning(
      'Mobile Inbox call failed: ${exception.reason.name} (${error.code})',
    );
    return exception;
  }

  /// Reset profile using native SDK
  Future<void> resetProfile() async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('resetProfile');
      _pushNotificationController.clearHeld();
      _pushActionController.clearHeld();
      _pushOpenedController.clearHeld();
    } catch (e) {
      throw KlaviyoException('Failed to reset profile: $e');
    }
  }

  /// Set badge count on the app icon (iOS only)
  Future<void> setBadgeCount(int count) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('setBadgeCount', {'count': count});
    } catch (e) {
      throw KlaviyoException('Failed to set badge count: $e');
    }
  }

  /// Enable or disable native SDK logging.
  ///
  /// Intentionally not guarded by _ensureInitialized — logging is a config
  /// toggle, not SDK state, and must be settable before initialize() to
  /// silence startup logging.
  Future<void> setLoggingEnabled(bool enabled) async {
    try {
      await _channel.invokeMethod('setLoggingEnabled', {'enabled': enabled});
    } catch (e) {
      throw KlaviyoException('Failed to set logging enabled: $e');
    }
  }

  /// Whether native SDK logging is currently enabled.
  ///
  /// Like [setLoggingEnabled], callable before initialize().
  Future<bool> isLoggingEnabled() async {
    try {
      final result = await _channel.invokeMethod<bool>('isLoggingEnabled');
      return result ?? true;
    } catch (e) {
      throw KlaviyoException('Failed to get logging state: $e');
    }
  }

  /// Stores the callback handles native code uses to run a background push
  /// data handler. Callable before initialize().
  Future<void> registerBackgroundPushDataHandler({
    required int dispatcherHandle,
    required int handlerHandle,
  }) async {
    try {
      await _channel.invokeMethod('registerBackgroundPushDataHandler', {
        'dispatcherHandle': dispatcherHandle,
        'handlerHandle': handlerHandle,
      });
    } catch (e) {
      throw KlaviyoException(
        'Failed to register background push data handler: $e',
      );
    }
  }

  /// Handle a Klaviyo universal tracking link URL
  /// Returns true if the URL is a valid Klaviyo tracking link, false otherwise
  ///
  /// Callable before initialize().
  Future<bool> handleUniversalTrackingLink(String url) async {
    try {
      final result = await _channel.invokeMethod<bool>(
        'handleUniversalTrackingLink',
        {'url': url},
      );
      return result ?? false;
    } catch (e) {
      throw KlaviyoException('Failed to handle universal tracking link: $e');
    }
  }

  bool Function(FormWillDisplay)? _formWillDisplayHandler;

  Future<void> registerFormWillDisplayHandler(
    bool Function(FormWillDisplay) handler,
  ) async {
    if (_eventSubscription == null) {
      _channel.setMethodCallHandler(_handleMethodCall);
    }
    final previous = _formWillDisplayHandler;
    _formWillDisplayHandler = handler;
    try {
      await _channel.invokeMethod<void>('registerFormWillDisplayHandler');
    } catch (e) {
      if (identical(_formWillDisplayHandler, handler)) {
        _formWillDisplayHandler = previous;
      }
      throw KlaviyoException('Failed to register form display handler: $e');
    }
  }

  Future<void> unregisterFormWillDisplayHandler() async {
    _formWillDisplayHandler = null;
    try {
      await _channel.invokeMethod<void>('unregisterFormWillDisplayHandler');
    } catch (e) {
      throw KlaviyoException('Failed to unregister form display handler: $e');
    }
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method != 'formWillDisplay') {
      throw MissingPluginException('No handler for method ${call.method}');
    }
    final handler = _formWillDisplayHandler;
    final arguments = call.arguments;
    if (handler == null || arguments is! Map) return true;

    try {
      return handler(
        FormWillDisplay(
          formId: arguments['formId'] as String? ?? '',
          formName: arguments['formName'] as String? ?? '',
          formType: arguments['formType'] as String? ?? '',
        ),
      );
    } catch (_) {
      return true;
    }
  }

  /// Handle native events from platform channels
  void _handleNativeEvent(dynamic event) {
    try {
      final Map<String, dynamic> eventData = _deepConvertMap(event);
      final String eventType = eventData['type'] as String? ?? '';

      switch (eventType) {
        case '_forms_listener_ready':
          final ready = _eventListenerReady;
          if (ready != null &&
              !ready.isCompleted &&
              eventData['listenerEpoch'] == _eventListenerEpoch) {
            ready.complete();
          }
          break;
        case '_forms_failure':
          if (_formsRegistered &&
              eventData['formsEpoch'] == _formsRegistrationEpoch) {
            _onFormsFailure?.call();
          }
          break;
        case 'push_notification_opened':
        case 'silent_push_received':
        case 'push_token_received':
        case 'push_token_error':
          final action = eventData.remove('action');
          _logger.info('Native push notification event: $eventType');
          _pushNotificationController.add(eventData);
          switch (eventType) {
            case 'push_notification_opened':
              _pushActionController.clearHeld();
              _pushOpenedController.add(
                action is Map<String, dynamic>
                    ? {...eventData, 'action': action}
                    : eventData,
              );
            case 'push_token_received':
            case 'push_token_error':
              _pushTokenController.add(eventData);
            case 'silent_push_received':
              _pushDataController.add(eventData);
          }
          break;
        case 'form_lifecycle_event':
          _logger.info('Native form event: $eventType');
          _formEventController.add(eventData);
          break;
        case 'auth_token_requested':
          _authTokenRequestController.add(eventData);
          break;
        case 'push_open_web_url':
        case 'push_action_button_tapped':
          // Log the type only; the payload carries CTA URLs (possible PII), so
          // keep the full payload out of INFO logs.
          _logger.info('Native push action event: $eventType');
          _pushActionController.add(eventData);
          break;
        case 'inbox_changed':
          // Payload-free invalidation: never log the map, there is nothing in
          // it to log and consumers only need the fact that it arrived.
          _logger.fine('Native inbox invalidation event received');
          _inboxChangedController.add(null);
          break;
        default:
          // Handle unknown event types
          break;
      }
    } catch (e) {
      _logger.warning('Error handling native event: $e');
    }
  }

  /// Recursively convert platform channel maps to Map`<`String, dynamic`>`
  Map<String, dynamic> _deepConvertMap(dynamic value) {
    assert(
      value == null || value is Map,
      '_deepConvertMap expected Map but got ${value.runtimeType}',
    );

    if (value is Map) {
      return value.map(
        (key, val) => MapEntry(key.toString(), _deepConvertValue(val)),
      );
    }
    return <String, dynamic>{};
  }

  /// Recursively convert values, handling nested maps and lists
  dynamic _deepConvertValue(dynamic value) {
    if (value is Map) {
      return _deepConvertMap(value);
    } else if (value is List) {
      return value.map(_deepConvertValue).toList();
    }
    return value;
  }

  /// Ensure SDK is initialized
  void _ensureInitialized() {
    if (!_isInitialized) {
      throw const KlaviyoNotInitializedException();
    }
  }

  /// Check if SDK is initialized
  bool get isInitialized => _isInitialized;

  /// Get current API key
  String? get apiKey => _apiKey;

  void _attachEventListener() {
    if (_eventSubscription != null) return;
    _channel.setMethodCallHandler(_handleMethodCall);
    _eventListenerReady = Completer<void>();
    _eventListenerEpoch =
        '$_formsEpochPrefix-listener-${Random().nextInt(1 << 32)}';
    _eventListenerReady!.future.ignore();
    _eventSubscription = _eventChannel.receiveBroadcastStream({
      'listenerEpoch': _eventListenerEpoch,
    }).listen(
      _handleNativeEvent,
      onError: (Object error) => _endEventListener(error),
      onDone: () => _endEventListener(
        const KlaviyoException('Native event listener ended'),
      ),
    );
  }

  void _clearFormsRegistration() {
    _onFormsFailure = null;
    _formsRegistered = false;
    _formsEpoch++;
  }

  void _endEventListener(Object error) {
    _clearFormsRegistration();
    final ready = _eventListenerReady;
    _eventListenerEpoch = null;
    if (ready != null && !ready.isCompleted) ready.completeError(error);
    final subscription = _eventSubscription;
    _eventSubscription = null;
    unawaited(subscription?.cancel());
    _logger.warning('Native event listener ended: $error');
  }

  /// No-op. Event streams stay open for the life of the app.
  @Deprecated('No longer needed. Will be removed in 1.0.')
  void dispose() {}
}
