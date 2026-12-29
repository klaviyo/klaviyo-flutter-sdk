import 'package:flutter/services.dart';
import 'package:meta/meta.dart';
import '../models/klaviyo_profile.dart';
import '../models/klaviyo_event.dart';
import '../models/klaviyo_subscription.dart';
import '../models/geofence.dart';
import '../models/inbox_content.dart';
import '../models/inbox_filter.dart';
import '../models/inbox_filters.dart';
import '../models/inbox_message_state_change.dart';
import '../models/inbox_page.dart';
import '../exceptions/klaviyo_exception.dart';
import '../utils/buffered_broadcast_stream_controller.dart';
import '../utils/channel_value_sanitizer.dart';
import '../utils/native_failure.dart';
import '../utils/profile_payload.dart';
import 'package:logging/logging.dart';

const _maxBufferedPushEvents = 50;

/// Bridge to the native SDKs over the `klaviyo_sdk` method channel and the
/// `klaviyo_events` event channel. Use [KlaviyoSDK] in apps.
class KlaviyoNativeWrapper {
  static const MethodChannel _channel = MethodChannel('klaviyo_sdk');
  static const EventChannel _eventChannel = EventChannel('klaviyo_events');

  static final KlaviyoNativeWrapper _instance =
      KlaviyoNativeWrapper._internal();

  /// Returns the shared wrapper instance.
  factory KlaviyoNativeWrapper() => _instance;

  KlaviyoNativeWrapper._internal();

  final Logger _logger = Logger('KlaviyoSDK');
  bool _isInitialized = false;
  bool _eventListenerAttached = false;

  // Stream controllers for native events – buffer events that arrive
  // before any listener subscribes, then flush on first subscription.
  // The pending push open takes one slot.
  final _formEventController =
      BufferedBroadcastStreamController<Map<String, dynamic>>();
  final _authTokenRequestController =
      BufferedBroadcastStreamController<Map<String, dynamic>>();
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

  /// Raw form lifecycle events from the native SDKs.
  Stream<Map<String, dynamic>> get onFormEvent => _formEventController.stream;

  /// Stream of native `auth_token_requested` events. Each event carries a
  /// correlation `id` under its `data` field; the Dart side responds via
  /// [respondToAuthTokenRequest]. This is internal bridge plumbing, not a
  /// user-facing stream — host apps drive auth tokens via [KlaviyoSDK].
  @internal
  Stream<Map<String, dynamic>> get onAuthTokenRequested =>
      _authTokenRequestController.stream;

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
      // Set up event listener only once — re-subscribing would cause duplicate
      // events or orphaned subscriptions. Use a dedicated flag rather than
      // _isInitialized so a failed first init doesn't re-subscribe on retry.
      if (!_eventListenerAttached) {
        _eventChannel.receiveBroadcastStream().listen(_handleNativeEvent);
        _eventListenerAttached = true;
      }

      // Always forward to native — allows re-initialization with a new API key
      await _channel.invokeMethod('initialize', {'apiKey': apiKey});

      _isInitialized = true;
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to initialize native SDK: $e', e, stackTrace);
    }
  }

  /// Set user profile using native SDK
  Future<void> setProfile(KlaviyoProfile profile) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('setProfile', {
        'profile': resolveProfilePayload(profile.toJson()),
      });
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to set profile: $e', e, stackTrace);
    }
  }

  /// Set user email using native SDK
  Future<void> setEmail(String email) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('setEmail', {'email': email});
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to set email: $e', e, stackTrace);
    }
  }

  /// Set user phone number using native SDK
  Future<void> setPhoneNumber(String phoneNumber) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('setPhoneNumber', {
        'phoneNumber': phoneNumber,
      });
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to set phone number: $e', e, stackTrace);
    }
  }

  /// Set external ID using native SDK
  Future<void> setExternalId(String externalId) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('setExternalId', {'externalId': externalId});
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to set external ID: $e', e, stackTrace);
    }
  }

  /// Get the email of the currently tracked profile from native SDK
  Future<String?> getEmail() async {
    _ensureInitialized();

    try {
      final result = await _channel.invokeMethod<String>('getEmail');
      return result;
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to get email: $e', e, stackTrace);
    }
  }

  /// Get the phone number of the currently tracked profile from native SDK
  Future<String?> getPhoneNumber() async {
    _ensureInitialized();

    try {
      final result = await _channel.invokeMethod<String>('getPhoneNumber');
      return result;
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to get phone number: $e', e, stackTrace);
    }
  }

  /// Get the external ID of the currently tracked profile from native SDK
  Future<String?> getExternalId() async {
    _ensureInitialized();

    try {
      final result = await _channel.invokeMethod<String>('getExternalId');
      return result;
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to get external ID: $e', e, stackTrace);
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
    } catch (e, stackTrace) {
      throw nativeFailure(
        'Failed to set profile properties: $e',
        e,
        stackTrace,
      );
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
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to track event: $e', e, stackTrace);
    }
  }

  /// Create a subscription using native SDK
  Future<void> createSubscription(KlaviyoSubscription subscription) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('createSubscription', {
        'subscription': subscription.toJson(),
      });
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to create subscription: $e', e, stackTrace);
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
    } catch (e, stackTrace) {
      throw nativeFailure(
        'Failed to register for push notifications: $e',
        e,
        stackTrace,
      );
    }
  }

  /// Set push token using native SDK
  Future<void> setPushToken(String token) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('setPushToken', {'token': token});
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to set push token: $e', e, stackTrace);
    }
  }

  /// Get push token from native SDK
  /// Returns the raw token string or null if no token is available
  Future<String?> getPushToken() async {
    _ensureInitialized();

    try {
      final result = await _channel.invokeMethod<String>('getPushToken');
      return result;
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to get push token: $e', e, stackTrace);
    }
  }

  /// The push notification tap that launched or relaunched the app from a
  /// killed state, or `null` if the app wasn't launched by a push tap.
  ///
  /// The map has the same shape as the `push_notification_opened` event
  /// behind [onPushOpenedEvent]. The same value is returned on every call for the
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
    } catch (e, stackTrace) {
      throw nativeFailure(
        'Failed to get initial push notification: $e',
        e,
        stackTrace,
      );
    }
  }

  /// Register for in-app forms using native SDK
  Future<void> registerForInAppForms({
    Map<String, dynamic>? configuration,
  }) async {
    _ensureInitialized();
    try {
      await _channel.invokeMethod('registerForInAppForms', {
        'configuration': configuration,
      });
    } catch (e, stackTrace) {
      throw nativeFailure(
        'Failed to register for in-app forms: $e',
        e,
        stackTrace,
      );
    }
  }

  /// Start a forms preview session in the native SDK
  Future<void> startFormsPreview(String token) async {
    _ensureInitialized();
    try {
      await _channel.invokeMethod('startFormsPreview', {'token': token});
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to start the forms preview', e, stackTrace);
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
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to end the forms preview: $e', e, stackTrace);
    }
  }

  /// Unregister from in-app forms using native SDK
  Future<void> unregisterFromInAppForms() async {
    _ensureInitialized();
    try {
      await _channel.invokeMethod('unregisterFromInAppForms');
    } catch (e, stackTrace) {
      throw nativeFailure(
        'Failed to unregister from in-app forms: $e',
        e,
        stackTrace,
      );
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
    } catch (e, stackTrace) {
      throw nativeFailure(
        'Failed to register auth token provider: $e',
        e,
        stackTrace,
      );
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
    } catch (e, stackTrace) {
      throw nativeFailure(
        'Failed to unregister auth token provider: $e',
        e,
        stackTrace,
      );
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
    } catch (e, stackTrace) {
      throw nativeFailure(
        'Failed to respond to auth token request: $e',
        e,
        stackTrace,
      );
    }
  }

  /// Register for geofencing using native SDK
  Future<void> registerGeofencing() async {
    _ensureInitialized();
    try {
      await _channel.invokeMethod('registerGeofencing');
    } catch (e, stackTrace) {
      throw nativeFailure(
        'Failed to register for geofencing: $e',
        e,
        stackTrace,
      );
    }
  }

  /// Unregister from geofencing using native SDK
  Future<void> unregisterGeofencing() async {
    _ensureInitialized();
    try {
      await _channel.invokeMethod('unregisterGeofencing');
    } catch (e, stackTrace) {
      throw nativeFailure(
        'Failed to unregister from geofencing: $e',
        e,
        stackTrace,
      );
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
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to get current geofences: $e', e, stackTrace);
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
      _pushOpenedController.clearHeld();
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to reset profile: $e', e, stackTrace);
    }
  }

  /// Set badge count on the app icon (iOS only)
  Future<void> setBadgeCount(int count) async {
    _ensureInitialized();

    try {
      await _channel.invokeMethod('setBadgeCount', {'count': count});
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to set badge count: $e', e, stackTrace);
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
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to set logging enabled: $e', e, stackTrace);
    }
  }

  /// Whether native SDK logging is currently enabled.
  ///
  /// Like [setLoggingEnabled], callable before initialize().
  Future<bool> isLoggingEnabled() async {
    try {
      final result = await _channel.invokeMethod<bool>('isLoggingEnabled');
      return result ?? true;
    } catch (e, stackTrace) {
      throw nativeFailure('Failed to get logging state: $e', e, stackTrace);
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
    } catch (e, stackTrace) {
      throw nativeFailure(
        'Failed to register background push data handler: $e',
        e,
        stackTrace,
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
    } catch (e, stackTrace) {
      throw nativeFailure(
        'Failed to handle universal tracking link: $e',
        e,
        stackTrace,
      );
    }
  }

  /// Handle native events from platform channels
  void _handleNativeEvent(dynamic event) {
    try {
      final Map<String, dynamic> eventData = _deepConvertMap(event);
      final String eventType = eventData['type'] as String? ?? '';

      switch (eventType) {
        case 'push_notification_opened':
          _logger.info('Native push notification event: $eventType');
          _pushOpenedController.add(eventData);
          break;
        case 'push_token_received':
        case 'push_token_error':
          _logger.info('Native push notification event: $eventType');
          _pushTokenController.add(eventData);
          break;
        case 'silent_push_received':
          _logger.info('Native push notification event: $eventType');
          _pushDataController.add(eventData);
          break;
        case 'form_lifecycle_event':
          _logger.info('Native form event: $eventType');
          _formEventController.add(eventData);
          break;
        case 'auth_token_requested':
          _authTokenRequestController.add(eventData);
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
      throw const KlaviyoException(
        'SDK not initialized. Call initialize() first.',
      );
    }
  }

  /// Check if SDK is initialized
  bool get isInitialized => _isInitialized;
}
