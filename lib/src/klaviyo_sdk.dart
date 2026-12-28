import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:meta/meta.dart';

import 'models/klaviyo_profile.dart';
import 'models/klaviyo_event.dart';
import 'models/klaviyo_subscription.dart';
import 'models/in_app_form_config.dart';
import 'models/geofence.dart';
import 'models/form_lifecycle_event.dart';
import 'models/auth_token.dart';
import 'models/klaviyo_push_action.dart';
import 'models/klaviyo_push_data.dart';
import 'models/klaviyo_push_opened.dart';
import 'models/klaviyo_push_token.dart';
import 'models/profile_property.dart';
import 'models/inbox_content.dart';
import 'models/inbox_filter.dart';
import 'models/inbox_filters.dart';
import 'models/inbox_message_state_change.dart';
import 'models/inbox_page.dart';
import 'enums/klaviyo_log_level.dart';
import 'services/background_push_data.dart';
import 'services/klaviyo_native_wrapper.dart';
import 'package:logging/logging.dart';

import 'exceptions/klaviyo_exception.dart';

/// Main Klaviyo SDK class for Flutter applications
/// This SDK acts as a thin wrapper around the native Klaviyo SDKs
/// All state is managed by the native SDKs - this class only forwards calls
class KlaviyoSDK {
  static final KlaviyoSDK _instance = KlaviyoSDK._internal();
  factory KlaviyoSDK() => _instance;
  KlaviyoSDK._internal() {
    // Required for per-logger level control. This is a global setting in
    // package:logging — without it, _logger.level is ignored and all loggers
    // share the root logger's level. Setting it to true is additive and is
    // the standard pattern for Dart libraries that manage their own log level.
    hierarchicalLoggingEnabled = true;
    _logger.level = _dartLogLevel;
  }

  // Native wrapper service — singleton, safe to construct eagerly
  // ignore: deprecated_member_use_from_same_package
  final KlaviyoNativeWrapper _nativeWrapper = KlaviyoNativeWrapper();
  final Logger _logger = Logger('KlaviyoSDK');

  // State
  bool _isInitialized = false;
  String? _apiKey;
  bool _loggingEnabled = true;
  Level _dartLogLevel = Level.INFO;

  // A single, permanent subscription to native `auth_token_requested` events,
  // attached lazily on first registration and never cancelled. The events flow
  // through a BufferedBroadcastStreamController, which queues events while it
  // has no listener; cancelling and re-subscribing would let a racing event
  // buffer during the gap and then replay a stale request id into a replacement
  // provider. Keeping one listener alive and gating on [_authTokenProvider]
  // avoids that — the handler consumes every event immediately and ignores any
  // that arrive while no provider is registered.
  StreamSubscription<Map<String, dynamic>>? _authTokenSubscription;
  AuthTokenProvider? _authTokenProvider;

  // Getters
  bool get isInitialized => _isInitialized;
  String? get apiKey => _apiKey;

  /// Initialize the Klaviyo SDK with your public API key.
  ///
  /// Can be called multiple times to re-initialize with a different API key,
  /// matching native Android and iOS SDK behavior.
  Future<KlaviyoSDK> initialize({required String apiKey}) async {
    try {
      await _nativeWrapper.initialize(apiKey: apiKey);

      _apiKey = apiKey;
      _isInitialized = true;
      _logger.info('Klaviyo SDK initialized successfully');

      return this;
    } catch (e) {
      throw KlaviyoException('Failed to initialize SDK: $e');
    }
  }

  /// Set user profile information
  /// Profile state is managed by the native SDK
  Future<void> setProfile(KlaviyoProfile profile) async {
    _ensureInitialized();

    try {
      await _nativeWrapper.setProfile(profile);
    } catch (e) {
      throw KlaviyoException('Failed to set profile: $e');
    }
  }

  /// Set profile email
  /// Calls the native SDK directly - native SDK manages profile state
  Future<void> setEmail(String email) async {
    _ensureInitialized();

    try {
      await _nativeWrapper.setEmail(email);
    } catch (e) {
      throw KlaviyoException('Failed to set email: $e');
    }
  }

  /// Set profile phone number
  /// Calls the native SDK directly - native SDK manages profile state
  Future<void> setPhoneNumber(String phoneNumber) async {
    _ensureInitialized();

    try {
      await _nativeWrapper.setPhoneNumber(phoneNumber);
    } catch (e) {
      throw KlaviyoException('Failed to set phone number: $e');
    }
  }

  /// Set external ID for the profile
  /// Calls the native SDK directly - native SDK manages profile state
  Future<void> setExternalId(String externalId) async {
    _ensureInitialized();

    try {
      await _nativeWrapper.setExternalId(externalId);
    } catch (e) {
      throw KlaviyoException('Failed to set external ID: $e');
    }
  }

  /// Get the email of the currently tracked profile, if set
  Future<String?> getEmail() async {
    _ensureInitialized();

    try {
      return await _nativeWrapper.getEmail();
    } catch (e) {
      throw KlaviyoException('Failed to get email: $e');
    }
  }

  /// Get the phone number of the currently tracked profile, if set
  Future<String?> getPhoneNumber() async {
    _ensureInitialized();

    try {
      return await _nativeWrapper.getPhoneNumber();
    } catch (e) {
      throw KlaviyoException('Failed to get phone number: $e');
    }
  }

  /// Get the external ID of the currently tracked profile, if set
  Future<String?> getExternalId() async {
    _ensureInitialized();

    try {
      return await _nativeWrapper.getExternalId();
    } catch (e) {
      throw KlaviyoException('Failed to get external ID: $e');
    }
  }

  /// Set profile properties
  /// Calls the native SDK directly - native SDK manages profile state
  ///
  /// Keys for standard attributes (see [ProfileProperty]) set the standard
  /// field. The identifier keys `email`, `phone_number` and `external_id` set
  /// the profile's identifiers, the same as [setEmail], [setPhoneNumber] and
  /// [setExternalId]. Number and bool values for standard text fields are sent
  /// as strings, and latitude and longitude accept numbers or numeric strings.
  /// Null values are ignored and don't clear a property. [DateTime] values,
  /// including nested ones, are sent as UTC ISO 8601 strings. Values the
  /// platform channel can't encode, such as [Duration], [Uri] or custom
  /// classes, are dropped with a warning and the other keys are still sent.
  /// Any other key is stored as a custom property.
  Future<void> setProfileProperties(Map<String, dynamic> properties) async {
    _ensureInitialized();

    try {
      await _nativeWrapper.setProfileProperties(properties);
      _logger.info('Profile properties set');
    } catch (e) {
      throw KlaviyoException('Failed to set profile properties: $e');
    }
  }

  /// Set a single profile attribute
  ///
  /// This is a convenience method to set a single profile property.
  /// To match the React Native SDK API.
  ///
  /// Example:
  /// ```dart
  /// await klaviyo.setProfileAttribute(ProfileProperty.firstName, 'John');
  /// ```
  ///
  /// [propertyKey] can be a [ProfileProperty] constant or any string.
  /// camelCase and snake_case spellings of standard keys (for example
  /// `firstName` or `first_name`) set the standard field on both platforms.
  /// `email`, `phone_number` and `external_id` set the identifier. Any other
  /// key is stored as a custom property. A null [value] is ignored, a
  /// [DateTime] is sent as a UTC ISO 8601 string, and a value the platform
  /// channel can't encode is dropped with a warning. See
  /// [setProfileProperties] for how values are converted.
  Future<void> setProfileAttribute(String propertyKey, dynamic value) async {
    await setProfileProperties({propertyKey: value});
  }

  /// Create a new event to track a profile's activity.
  Future<void> createEvent(KlaviyoEvent event) async {
    _ensureInitialized();

    try {
      await _nativeWrapper.trackEvent(event);
      _logger.info('Event tracked: ${event.name.name}');
    } catch (e) {
      throw KlaviyoException('Failed to track event: $e');
    }
  }

  /// Subscribe the current profile to a Klaviyo list.
  ///
  /// Set the profile's email and/or phone number **before** calling this — the
  /// native SDKs validate the request against the current profile's identifiers
  /// and drop it with a warning if a requested channel has no identifier.
  ///
  /// Push subscriptions are not created through this API.
  ///
  /// Example:
  /// ```dart
  /// // Request specific consent per channel
  /// await klaviyo.createSubscription(
  ///   KlaviyoSubscription(
  ///     listId: 'ABC123',
  ///     channels: const KlaviyoSubscriptionChannels(
  ///       email: {EmailConsent.marketing},
  ///       sms: {MessagingConsent.marketing},
  ///     ),
  ///   ),
  /// );
  ///
  /// // Request marketing consent on every identified channel
  /// await klaviyo.createSubscription(
  ///   KlaviyoSubscription.allAvailableMarketing(listId: 'ABC123'),
  /// );
  /// ```
  Future<void> createSubscription(KlaviyoSubscription subscription) async {
    _ensureInitialized();

    try {
      await _nativeWrapper.createSubscription(subscription);
      _logger.info('Subscription requested for list: ${subscription.listId}');
    } catch (e) {
      throw KlaviyoException('Failed to create subscription: $e');
    }
  }

  /// Register for push notifications
  ///
  /// This method triggers push notification registration on both platforms:
  /// - **iOS**: Triggers APNs registration. The token is automatically captured
  ///   and forwarded to the Klaviyo SDK.
  /// - **Android**: Fetches the FCM token and registers it with the Klaviyo SDK.
  ///
  /// After calling this method, you can listen for the token via [onPushToken]:
  /// ```dart
  /// klaviyo.onPushToken.listen(
  ///   (token) => log('${token.type.name} token received'),
  ///   onError: (Object error) => log('Token error: $error'),
  /// );
  /// ```
  Future<void> registerForPushNotifications() async {
    _ensureInitialized();
    await _nativeWrapper.registerForPushNotifications();
  }

  /// Set push token
  ///
  /// Takes the token string itself. For a token received on [onPushToken], pass
  /// [KlaviyoPushToken.token].
  Future<void> setPushToken(String token) async {
    _ensureInitialized();
    await _nativeWrapper.setPushToken(token);
  }

  /// Get push token
  ///
  /// Note: On iOS, the token may not be immediately available after calling
  /// [registerForPushNotifications]. For immediate access to the token,
  /// listen to [onPushToken] instead.
  Future<String?> getPushToken() async {
    _ensureInitialized();
    return await _nativeWrapper.getPushToken();
  }

  /// Handle push notification received
  @Deprecated(
    'No longer needed; push tracking is automatic. Will be removed in 1.0.',
  )
  Future<void> handlePushNotificationReceived(
    Map<String, dynamic> userInfo,
  ) async {
    _ensureInitialized();
    // Native SDK handles this automatically
    _logger.info('Push notification received');
  }

  /// Handle push notification opened
  @Deprecated(
    'No longer needed; push tracking is automatic. Will be removed in 1.0.',
  )
  Future<void> handlePushNotificationOpened(
    Map<String, dynamic> userInfo,
  ) async {
    _ensureInitialized();
    // Native SDK handles this automatically
    _logger.info('Push notification opened');
  }

  /// Register for in-app forms
  ///
  /// Requests native Forms registration. Completion does not confirm native
  /// acceptance or forms readiness; platform-channel errors are logged.
  /// Repeated calls replace [InAppFormConfig.onFailure] immediately (omission
  /// clears it). Scalar configuration applies to the next native load; an active
  /// load is not restarted. Failures require an explicit host retry.
  Future<void> registerForInAppForms({InAppFormConfig? configuration}) async {
    _ensureInitialized();
    try {
      await _nativeWrapper.registerForInAppForms(
        configuration: configuration?.toJson(),
        onFailure: configuration?.onFailure,
      );
      _logger.info('Registered for in-app forms');
    } on KlaviyoException catch (e) {
      _logger.warning('Failed to register for in-app forms: ${e.message}');
    }
  }

  /// Start a draft in-app forms preview session with a preview token from the
  /// Klaviyo form editor.
  ///
  /// Starting a preview is like unregistering and registering again: if forms
  /// are registered, the current session is torn down, dismissing any form on
  /// screen, and a new session starts that loads draft forms. If
  /// [registerForInAppForms] hasn't been called yet, the token is held and the
  /// preview starts when forms register; no forms are shown before then.
  ///
  /// A preview token is a short-lived credential for on-device testing of
  /// draft forms. The native SDKs keep it in memory only and never persist or
  /// log it. A malformed token is ignored and changes nothing.
  /// [unregisterFromInAppForms] also ends the preview.
  Future<void> startFormsPreview(String token) async {
    _ensureInitialized();
    try {
      await _nativeWrapper.startFormsPreview(token);
      _logger.info('Started forms preview');
    } on KlaviyoException catch (e) {
      _logger.warning('Failed to start the forms preview: ${e.message}');
    }
  }

  /// End the draft in-app forms preview session. If forms are registered, they
  /// restart with published forms.
  Future<void> endFormsPreview() async {
    _ensureInitialized();
    try {
      await _nativeWrapper.endFormsPreview();
      _logger.info('Ended forms preview');
    } on KlaviyoException catch (e) {
      _logger.warning('Failed to end the forms preview: ${e.message}');
    }
  }

  /// Start a forms preview from a deep link, such as the link or QR code from
  /// the Klaviyo form editor's **Preview on device** button.
  ///
  /// Forwards [url] to the native SDK and returns true only when the native
  /// SDK started a preview — that is, the link carries a well-formed
  /// `klaviyo-forms-preview` token. Returns false, changing nothing, for
  /// every other link and on any failure, so call it first from your deep
  /// link handling and fall through when it returns false.
  ///
  /// Never throws: a badly encoded query or an unreachable native side
  /// returns false. Safe to call before [initialize] for cold-start links;
  /// the native SDKs hold the token until forms register.
  Future<bool> handleFormsPreviewLink(Uri url) async {
    try {
      if (url.queryParameters.isEmpty) return false;
    } on FormatException {
      return false;
    }
    return _nativeWrapper.handleFormsPreviewLink(url.toString());
  }

  /// Requests native presentation of [formId] after [registerForInAppForms].
  ///
  /// Completion does not confirm native acceptance, readiness, or presentation.
  /// Platform-channel errors are logged. Native SDKs validate [formId].
  Future<void> openForm(String formId) async {
    _ensureInitialized();
    try {
      await _nativeWrapper.openForm(formId);
      _logger.info('Form open requested: $formId');
    } on KlaviyoException catch (e) {
      _logger.warning('Failed to request form opening: ${e.message}');
    }
  }

  /// Unregister from in-app forms
  Future<void> unregisterFromInAppForms() async {
    _ensureInitialized();
    try {
      await _nativeWrapper.unregisterFromInAppForms();
      _logger.info('Unregistered from in-app forms');
    } on KlaviyoException catch (e) {
      _logger.warning('Failed to unregister from in-app forms: ${e.message}');
    }
  }

  // ============================================================================
  // Auth Token (JWT) — personalized In-App Forms
  // ============================================================================

  /// Registers a provider that the native SDK invokes when it needs to acquire
  /// or refresh an authentication token (JWT) for the current end-user.
  ///
  /// The Flutter SDK is a thin bridge: token state management (caching,
  /// proactive refresh, WebView injection, and token logging) lives in the
  /// native iOS and Android SDKs. A native caller's timeout does not cancel the
  /// Future returned by [provider]; the provider must bound its own work.
  ///
  /// Calling this replaces any previously-registered provider. See
  /// [AuthTokenProvider] for the provider contract, including how to signal a
  /// connectivity failure so the native SDK can retry on reconnect.
  Future<void> registerAuthTokenProvider(AuthTokenProvider provider) async {
    _ensureInitialized();

    // Attach the single permanent listener once (see [_authTokenSubscription]).
    _authTokenSubscription ??= _nativeWrapper.onAuthTokenRequested.listen(
      _handleAuthTokenRequest,
    );

    // Re-register: tear down the native provider first so it drains any pending
    // requests before the replacement takes over. The Dart listener stays put;
    // swapping [_authTokenProvider] is what redirects future requests.
    if (_authTokenProvider != null) {
      try {
        await _nativeWrapper.unregisterAuthTokenProvider();
      } catch (e) {
        _logger.warning('Failed to tear down previous auth token provider: $e');
      }
    }

    _authTokenProvider = provider;

    try {
      await _nativeWrapper.registerAuthTokenProvider();
      _logger.info('Auth token provider registered');
    } catch (e) {
      _authTokenProvider = null;
      throw KlaviyoException('Failed to register auth token provider: $e');
    }
  }

  /// Detaches the auth token provider and turns personalization off.
  /// This is not a logout; use [resetProfile] to clear the current profile.
  ///
  /// Clears the active provider (so any further native request is ignored) and
  /// forwards to the native SDK's `unregisterAuthTokenProvider()`, which clears
  /// the provider and tears down its token state. Re-registering afterward
  /// works normally. The permanent event listener is intentionally left
  /// attached (see [_authTokenSubscription]).
  Future<void> unregisterAuthTokenProvider() async {
    _ensureInitialized();

    _authTokenProvider = null;

    try {
      await _nativeWrapper.unregisterAuthTokenProvider();
      _logger.info('Auth token provider unregistered');
    } catch (e) {
      throw KlaviyoException('Failed to unregister auth token provider: $e');
    }
  }

  /// Handles a single native `auth_token_requested` event: invokes the active
  /// host provider and relays the outcome back to native. Never logs the token.
  Future<void> _handleAuthTokenRequest(Map<String, dynamic> event) async {
    final id = parseAuthTokenRequestedEventId(event);
    if (id == null) {
      _logger.warning('Ignoring auth token request with invalid id');
      return;
    }

    final provider = _authTokenProvider;
    String? jwt;
    String? responseError;
    var isConnectivityError = false;

    if (provider == null) {
      _logger.info('Auth token request received with no active provider');
      responseError = 'No auth token provider registered';
    } else {
      _logger.info('Auth token provider event received');
      try {
        final token = await provider();
        if (!identical(_authTokenProvider, provider)) {
          _logger.info(
            'Auth token provider changed during fetch; discarding result for $id',
          );
          responseError = 'Auth token provider changed during fetch';
        } else if (token.isEmpty) {
          throw const KlaviyoException(
            'Auth token provider resolved without a token',
          );
        } else {
          jwt = token;
        }
      } catch (error) {
        final classified = classifyAuthTokenProviderError(error);
        responseError = classified.message;
        isConnectivityError = classified.isConnectivityError;
        _logger.warning(
          'Auth token provider failed for request $id: ${classified.message}',
        );
      }
    }

    try {
      await _nativeWrapper.respondToAuthTokenRequest(
        id,
        jwt: jwt,
        error: responseError,
        isConnectivityError: isConnectivityError,
      );
      if (jwt != null) {
        _logger.info('Auth token response sent to native');
      }
    } catch (error) {
      _logger.warning('Failed to send auth token response to native: $error');
    }
  }

  /// Begin monitoring geofences configured in your Klaviyo account
  /// Requires location permissions to be granted by user
  Future<void> registerGeofencing() async {
    _ensureInitialized();
    try {
      await _nativeWrapper.registerGeofencing();
      _logger.info('Registered for geofencing');
    } on KlaviyoException catch (e) {
      _logger.warning('Failed to register for geofencing: ${e.message}');
    }
  }

  /// Stop monitoring all geofences
  Future<void> unregisterGeofencing() async {
    _ensureInitialized();
    try {
      await _nativeWrapper.unregisterGeofencing();
      _logger.info('Unregistered from geofencing');
    } on KlaviyoException catch (e) {
      _logger.warning('Failed to unregister from geofencing: ${e.message}');
    }
  }

  /// Get currently monitored geofences
  ///
  /// **This is for internal use only and should not be used in production applications.**
  ///
  /// This method is provided for demonstration and debugging purposes only.
  /// It provides the same functionality as the native platform's geofence monitoring APIs.
  @internal
  Future<List<Geofence>> getCurrentGeofences() async {
    _ensureInitialized();
    try {
      return await _nativeWrapper.getCurrentGeofences();
    } on KlaviyoException catch (e) {
      _logger.warning('Failed to get current geofences: ${e.message}');
      return [];
    }
  }

  // ============================================================================
  // Deep Linking
  // ============================================================================

  /// Handle a Klaviyo universal tracking link
  ///
  /// Checks if the provided URL is a Klaviyo tracking link (format: `https://domain/u/...`).
  /// If it is, the native SDK will track the click event and resolve the destination URL.
  /// Our native SDK will then broadcast the deeplink to Flutter for navigation
  ///
  /// **Integration Pattern:**
  /// ```dart
  /// // Using go_router
  /// final router = GoRouter(
  ///   routes: [...],
  ///   redirect: (context, state) {
  ///     // Fire-and-forget - Klaviyo tracks in background
  ///     KlaviyoSDK().handleUniversalTrackingLink(state.uri.toString());
  ///     return null; // Continue with normal navigation
  ///   },
  /// );
  /// ```
  ///
  /// This is a synchronous operation that validates the URL and returns immediately.
  /// The native SDK handles tracking and link resolution in the background (fire-and-forget).
  ///
  /// Safe to call before [initialize]; this method never throws.
  ///
  /// Returns `true` if the URL matches the Klaviyo tracking link pattern, `false` otherwise.
  bool handleUniversalTrackingLink(String url) {
    // Validate empty/null URL
    if (url.trim().isEmpty) {
      _logger.warning('[DeepLink SDK] Error: Empty tracking link provided');
      return false;
    }

    // Validate that the URL is a Klaviyo universal tracking link using regex
    // Pattern: https://domain/u/path
    final klaviyoTrackingLinkPattern = RegExp(r'^https:\/\/[^/]+\/u\/.*$');

    if (!klaviyoTrackingLinkPattern.hasMatch(url)) {
      _logger.warning(
        '[DeepLink SDK] URL does not match Klaviyo tracking link pattern',
      );
      return false;
    }

    // Fire-and-forget the native call - we don't await or handle errors
    // since this is a synchronous operation from the caller's perspective
    _nativeWrapper.handleUniversalTrackingLink(url).then((isKlaviyoLink) {
      if (isKlaviyoLink) {
        _logger.info('Link $url handled by native layer');
      } else {
        _logger.warning('Link $url rejected by native SDK');
      }
    }).catchError((e) {
      _logger.warning('Failed to handle universal tracking link $url: $e');
    });

    return true;
  }

  /// Reset the current profile (useful for logout)
  /// Profile state is managed by the native SDK
  ///
  /// **The native SDKs also clear the entire Mobile Inbox**, for every
  /// company, so one profile's messages are never shown to the next.
  Future<void> resetProfile() async {
    _ensureInitialized();

    try {
      await _nativeWrapper.resetProfile();
      _logger.info('Profile reset');
    } catch (e) {
      throw KlaviyoException('Failed to reset profile: $e');
    }
  }

  /// Reset the current profile (useful for logout)
  /// Profile state is managed by the native SDK
  void setBadgeCount(int count) {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      _ensureInitialized();
      _nativeWrapper.setBadgeCount(count).then((_) {
        _logger.info('Set the badge count to $count');
      }).catchError((Object e) {
        _logger.warning('Failed to set the badge count to $count: $e');
      });
    } else {
      // Android does not support badge count
      _logger.warning(
        'Setting badge count via the Klaviyo SDK is unsupported on Android.',
      );
    }
  }

  /// Set log level for Flutter-side logging only
  /// Note: This only affects Flutter console logs, not native SDK logs.
  /// While logging is disabled via [setLoggingEnabled], the new level is
  /// stored and takes effect once logging is re-enabled.
  @Deprecated('Use setLoggingEnabled instead. Will be removed in 1.0.')
  void setLogLevel(KlaviyoLogLevel logLevel) {
    _dartLogLevel = logLevel.toLevel();
    if (_loggingEnabled) {
      _logger.level = _dartLogLevel;
    }
  }

  /// Enable or disable all Klaviyo SDK logging.
  ///
  /// This one toggle controls both the native SDK loggers and this plugin's
  /// Dart-side logs (the `KlaviyoSDK` logger from `package:logging`).
  /// Logging is enabled by default. Safe to call before [initialize] —
  /// useful for silencing logs emitted during SDK startup.
  ///
  /// Platform notes:
  /// - **iOS**: does not affect `KlaviyoSwiftExtension`, which runs in a
  ///   separate app-extension process.
  /// - **Android**: disabling sets the native SDK log level to `None`;
  ///   re-enabling restores the level in effect before it was disabled.
  Future<void> setLoggingEnabled(bool enabled) async {
    try {
      await _nativeWrapper.setLoggingEnabled(enabled);
    } catch (e) {
      throw KlaviyoException('Failed to set logging enabled: $e');
    }

    // Only mirror the state on the Dart side once the native call succeeds,
    // so Dart and native logging can't disagree after a failure.
    _loggingEnabled = enabled;
    _logger.level = enabled ? _dartLogLevel : Level.OFF;
  }

  /// Whether native SDK logging is currently enabled.
  ///
  /// Safe to call before [initialize].
  Future<bool> isLoggingEnabled() async {
    try {
      return await _nativeWrapper.isLoggingEnabled();
    } catch (e) {
      throw KlaviyoException('Failed to get logging state: $e');
    }
  }

  /// Registers [handler] to receive Klaviyo push data that arrives while the
  /// app is in the background or not running.
  ///
  /// Push data is delivered for every silent push, and for every visible push
  /// that carries key/value pairs. Each push goes to exactly one place, chosen
  /// natively from the app state when it arrives: while the app is in the
  /// foreground it is emitted on [onPushData]; otherwise it is passed to
  /// [handler]. With no handler registered, background push data is dropped.
  ///
  /// [handler] must be a top-level or static function annotated with
  /// `@pragma('vm:entry-point')`. On Android it can run in a separate isolate
  /// with no UI, so it must not touch widgets or in-memory app state. It should
  /// complete within about 20 seconds on Android and 25 seconds on iOS; the
  /// platform may suspend or kill the app after that.
  ///
  /// Call it in `main()` before `runApp`, on every launch. It can be called
  /// before [initialize]. On Android, if the handler runs in a process with no
  /// Flutter engine, the SDK is initialized with the last API key passed to
  /// [initialize] before [handler] runs.
  ///
  /// Throws an [ArgumentError] if [handler] is not a top-level or static
  /// function, and a [KlaviyoException] if the native registration fails.
  static Future<void> onBackgroundPushData(
    KlaviyoBackgroundPushDataHandler handler,
  ) async {
    final handles = attachBackgroundPushDataHandler(handler);
    await KlaviyoNativeWrapper().registerBackgroundPushDataHandler(
      dispatcherHandle: handles['dispatcherHandle']!,
      handlerHandle: handles['handlerHandle']!,
    );
  }

  /// Get push notification events stream
  ///
  /// `silent_push_received` events carry the same pushes as [onPushData] and
  /// fire only while the app is in the foreground.
  ///
  /// A `push_notification_opened` event that arrives before anyone subscribes
  /// (for example, the tap that launched the app) is buffered; only the most
  /// recent one is kept. The first subscriber receives it once, then the
  /// buffer is cleared, so later subscribers don't receive it. Use
  /// [getInitialPushNotification] to read the launch tap whenever you need it.
  @Deprecated(
    'Use onPushToken for tokens and token errors, onPushOpened for opens, '
    'and onPushData for silent pushes. Will be removed in 1.0.',
  )
  Stream<Map<String, dynamic>> get onPushNotification =>
      _nativeWrapper.onPushNotification;

  /// Push tokens delivered by the platform.
  ///
  /// Emits a [KlaviyoPushToken] with [KlaviyoPushTokenType.apns] on iOS or
  /// [KlaviyoPushTokenType.fcm] on Android, including when FCM rotates the token.
  /// The stream emits independently of native token forwarding. If you disable
  /// forwarding, pass the event's [KlaviyoPushToken.token] to [setPushToken].
  /// A registration failure arrives as a [KlaviyoException] stream error with
  /// code `PUSH_TOKEN_ERROR`; handle it with `onError`. Tokens and errors that
  /// reach Dart before anyone listens go to the first listener.
  Stream<KlaviyoPushToken> get onPushToken =>
      _nativeWrapper.onPushTokenEvent.transform(
        StreamTransformer.fromHandlers(
          handleData: (event, sink) {
            final data = event['data'];
            final value = data is Map ? data : const {};
            if (event['type'] == 'push_token_error') {
              sink.addError(
                KlaviyoException(
                  '${value['error'] ?? 'Unknown push token error'}',
                  code: 'PUSH_TOKEN_ERROR',
                ),
              );
              return;
            }
            final token = value['token'];
            if (token is String && token.isNotEmpty) {
              sink.add(
                KlaviyoPushToken(
                  token: token,
                  type: defaultTargetPlatform == TargetPlatform.iOS
                      ? KlaviyoPushTokenType.apns
                      : KlaviyoPushTokenType.fcm,
                ),
              );
            } else {
              _logger.warning('Dropping push token event with no token');
            }
          },
        ),
      );

  /// Klaviyo pushes the user tapped.
  ///
  /// Emits exactly one [KlaviyoPushOpened] per tap, whether the user tapped
  /// the notification body, an action button, or a push that opens a web URL.
  /// [KlaviyoPushOpened.tap] says which.
  ///
  /// An open that arrives before anyone subscribes (for example, the tap that
  /// launched the app) is held; only the most recent one is kept. The first
  /// subscriber receives it once, then the hold clears, so later subscribers
  /// don't receive it. Use [getInitialPushNotification] to read the launch tap
  /// whenever you need it.
  Stream<KlaviyoPushOpened> get onPushOpened =>
      _nativeWrapper.onPushOpenedEvent.map(KlaviyoPushOpened.fromMap);

  /// Klaviyo push data received while the app is in the foreground.
  ///
  /// Emits for every silent push, and for every visible push that carries
  /// key/value pairs. A visible push with key/value pairs therefore also
  /// emits on [onPushOpened] if the user taps it. Push data that arrives in
  /// the background or while the app is not running goes to the handler
  /// registered with [onBackgroundPushData] instead.
  ///
  /// Push data that arrives with no listener goes to the first listener.
  Stream<KlaviyoPushData> get onPushData =>
      _nativeWrapper.onPushDataEvent.map((event) {
        final data = event['data'];
        return KlaviyoPushData(
          data is Map<String, dynamic> ? data : <String, dynamic>{},
        );
      });

  /// The push notification tap that launched or relaunched the app from a
  /// killed state, or `null` if the app wasn't launched by a push tap.
  ///
  /// Returns the same [KlaviyoPushOpened] that [onPushOpened] emits for that
  /// tap, with [KlaviyoPushOpened.tap], [KlaviyoPushOpened.button] and
  /// [KlaviyoPushOpened.webUrl] set the same way. Every call returns the same
  /// tap for the life of the process, including after the first
  /// [onPushOpened] subscriber has received that event, so it can be read
  /// whenever it's needed (for example, by a router at startup). Taps while
  /// the app is running never set it, and [resetProfile] clears it.
  ///
  /// Safe to call before [initialize].
  Future<KlaviyoPushOpened?> getInitialPushNotification() async {
    try {
      final launchTap = await _nativeWrapper.getInitialPushNotification();
      return launchTap == null ? null : KlaviyoPushOpened.fromMap(launchTap);
    } catch (e) {
      throw KlaviyoException('Failed to get initial push notification: $e');
    }
  }

  /// Get form events stream
  @Deprecated('Use onFormLifecycleEvent instead. Will be removed in 1.0.')
  Stream<Map<String, dynamic>> get onFormEvent => _nativeWrapper.onFormEvent;

  /// Get typed form lifecycle events stream.
  ///
  /// Filters for `form_lifecycle_event` type and parses the native map into a
  /// [FormLifecycleEvent]. Malformed events are logged and dropped rather than
  /// crashing the stream.
  Stream<FormLifecycleEvent> get onFormLifecycleEvent =>
      _nativeWrapper.onFormEvent
          .where((event) => event['type'] == 'form_lifecycle_event')
          .expand((event) {
        try {
          return [FormLifecycleEvent.fromMap(event)];
        } catch (e) {
          _logger.warning('Dropping malformed form lifecycle event: $e');
          return [];
        }
      });

  /// Get typed push action events stream.
  ///
  /// Emits a [KlaviyoPushAction] when a user taps a push whose action opens an
  /// external web URL ([OpenWebUrl]), or taps an action button on a push
  /// ([ActionButtonTapped]). Filters for the `push_open_web_url` and
  /// `push_action_button_tapped` event types and parses the native map.
  /// Malformed events are logged and dropped rather than crashing the stream.
  ///
  /// A push action that arrives before anyone subscribes is buffered; only the
  /// most recent one is kept, and each new push open clears it. The first
  /// subscriber receives it once, then the buffer is cleared, so later
  /// subscribers don't receive it. Use [getInitialPushNotification] to read
  /// the launch tap whenever you need it.
  @Deprecated(
    'Use onPushOpened instead; it carries the tapped button or web URL. '
    'Will be removed in 1.0.',
  )
  Stream<KlaviyoPushAction> get onPushAction => _nativeWrapper.onPushActionEvent
          .where(
        (event) =>
            event['type'] == 'push_open_web_url' ||
            event['type'] == 'push_action_button_tapped',
      )
          .expand((event) {
        try {
          return [KlaviyoPushAction.fromMap(event)];
        } catch (e) {
          _logger.warning('Dropping malformed push action event: $e');
          return [];
        }
      });

  // ============================================================================
  // Mobile Inbox
  // ============================================================================

  /// One page of the Mobile Inbox, newest first.
  ///
  /// Pages are per-company: reads cover the company this session was
  /// initialized with, and a page is empty before [initialize].
  ///
  /// [pageSize] is clamped by the native SDKs to 1 through 100; the default is
  /// 20. Pass a previous page's [InboxPage.nextCursor] as [cursor] to continue.
  /// The cursor is opaque — pass it back, never parse or build one.
  ///
  /// [readFilter] and [archiveFilter] choose which messages the page holds.
  /// They are independent: each narrows the page on its own axis, so
  /// `readFilter: InboxReadFilter.unread` alone means "unread and not
  /// archived". **Archived messages are hidden by default** — [archiveFilter]
  /// defaults to [InboxArchiveFilter.active], so an archive view must ask for
  /// [InboxArchiveFilter.archived] or [InboxArchiveFilter.all].
  ///
  /// [types] limits the page to those message types. Null, the default, returns
  /// every type, including [InboxMessageType.unknown]; an empty set returns
  /// nothing.
  ///
  /// A cursor is only valid with the filters and [types] it was issued under.
  /// Reusing one with different filters or types surfaces as
  /// [KlaviyoInboxErrorReason.invalidCursor]; restart paging from the first
  /// page when that happens.
  ///
  /// Throws [KlaviyoInboxException] when the native inbox fails. When
  /// [KlaviyoInboxErrorReason.invalidCursor] is reported, the cursor did not
  /// come from this inbox (or these filters): restart paging from the first
  /// page.
  ///
  /// Example:
  /// ```dart
  /// // Unread messages that are not archived (the default archive filter).
  /// var page = await klaviyo.fetchInboxPage(
  ///   readFilter: InboxReadFilter.unread,
  /// );
  /// while (page.nextCursor != null) {
  ///   page = await klaviyo.fetchInboxPage(
  ///     readFilter: InboxReadFilter.unread,
  ///     cursor: page.nextCursor,
  ///   );
  /// }
  ///
  /// // The archive: archived messages only, read or unread.
  /// final archived = await klaviyo.fetchInboxPage(
  ///   archiveFilter: InboxArchiveFilter.archived,
  /// );
  /// ```
  Future<InboxPage> fetchInboxPage({
    int pageSize = 20,
    String? cursor,
    InboxReadFilter readFilter = InboxReadFilter.all,
    InboxArchiveFilter archiveFilter = InboxArchiveFilter.active,
    Set<InboxMessageType>? types,
  }) async {
    return _nativeWrapper.fetchInboxPage(
      pageSize: pageSize,
      cursor: cursor,
      readFilter: readFilter,
      archiveFilter: archiveFilter,
      types: types,
    );
  }

  /// The number of the current company's messages that are unread and not
  /// archived.
  ///
  /// Zero when nothing has been captured yet. This is the inbox's own count,
  /// which is independent of the app-icon badge an individual push carried.
  ///
  /// [types] counts only those message types. Null, the default, counts every
  /// type, including [InboxMessageType.unknown]; pass the types your app shows
  /// so a badge matches the list. An empty set counts nothing.
  Future<int> fetchInboxUnreadCount({Set<InboxMessageType>? types}) async {
    return _nativeWrapper.fetchInboxUnreadCount(types: types);
  }

  /// Puts a message into [state].
  ///
  /// Read and archived are independent, so archiving leaves a message read or
  /// unread. Applying a state a message already reflects does nothing.
  ///
  /// Returns whether this device has [messageId], whether or not the change
  /// altered it — false when it does not, for example because retention removed
  /// it. Throws [KlaviyoInboxException] when the native store fails.
  Future<bool> updateInboxMessageState(
    String messageId,
    InboxMessageStateChange state,
  ) async {
    return _nativeWrapper.updateInboxMessageState(messageId, state);
  }

  /// Reports that the user tapped an inbox message, or one of its buttons, as
  /// a `Clicked Inbox Message` event for the current profile.
  ///
  /// Call this when the user taps, separately from [updateInboxMessageState]: a
  /// click never marks a message read or archived, and a state change never
  /// records a click. The SDK does not open the destination, so navigation
  /// stays with your app.
  ///
  /// The click is queued and sent with the rest of the SDK's analytics, so it is
  /// kept while offline and retried. It is recorded from the message stored on
  /// this device, so nothing is recorded once the message is gone.
  ///
  /// [actionId] is the tapped button's `InboxAction.id`; omit it for a tap on
  /// the message itself. [properties] are extra values recorded on the event,
  /// such as which UI element the user tapped. A key that matches one of the
  /// SDK's own properties, such as `Action Type`, is dropped, so the SDK's value
  /// is always the one recorded.
  ///
  /// Returns true when the click was queued, and false when this device has no
  /// message with [messageId] or the message has no button [actionId], which
  /// includes before [initialize]. Throws [KlaviyoInboxException] when the
  /// native store fails, and [ArgumentError] when [messageId] or [actionId] is
  /// empty.
  Future<bool> trackInboxMessageClick(
    String messageId, {
    String? actionId,
    Map<String, Object>? properties,
  }) async {
    return _nativeWrapper.trackInboxMessageClick(
      messageId,
      actionId: actionId,
      properties: properties,
    );
  }

  /// Fires when the inbox may have changed: a push was captured, a message's
  /// state changed, or messages were cleared.
  ///
  /// The event carries no payload — re-fetch whatever you are showing.
  ///
  /// **This is a best-effort invalidation, not durable delivery.** Changes that
  /// happen while nothing is subscribed collapse into one signal, delivered to
  /// the next subscriber. Changes while the app is suspended may be missed. A
  /// consumer must therefore *also* fetch on startup, on resume (e.g.
  /// `AppLifecycleState.resumed`), and immediately after subscribing. Treat
  /// this stream as a hint that shortens the wait, never as the source of
  /// truth.
  Stream<void> get inboxChanged => _nativeWrapper.onInboxChanged;

  /// Puts every message that matches [filter] into [state], returning how many
  /// changed.
  ///
  /// The bulk form of [updateInboxMessageState], applied to the current
  /// company's messages in one change, so [inboxChanged] listeners fire once.
  ///
  /// A message already in [state] is never matched, so it is not counted and
  /// not changed, and repeating the call returns 0. That means a filter that
  /// allows only such messages changes nothing: `read` with
  /// `InboxFilter.where(InboxReadFilter.read, ...)`, `unread` with the `unread`
  /// filter, `archived` with the `archived` archive filter, or `unarchived`
  /// with `active`. To unarchive, ask for archived messages.
  ///
  /// ```dart
  /// // Archive everything.
  /// await klaviyo.updateInboxMessageStates(
  ///   InboxMessageStateChange.archived,
  ///   InboxFilter.allMessages,
  /// );
  ///
  /// // Mark everything visible in the inbox as read.
  /// await klaviyo.updateInboxMessageStates(
  ///   InboxMessageStateChange.read,
  ///   InboxFilter.where(InboxReadFilter.unread, InboxArchiveFilter.active),
  /// );
  /// ```
  ///
  /// [filter] is required: there is no default, so a bulk change never has to
  /// guess which messages were meant. Its [InboxFilter.types] narrows the
  /// change to those message types; null matches every type. The state is local to this device, like
  /// [updateInboxMessageState]. Throws [KlaviyoInboxException] when the native
  /// store fails.
  Future<int> updateInboxMessageStates(
    InboxMessageStateChange state,
    InboxFilter filter,
  ) async {
    return _nativeWrapper.updateInboxMessageStates(state, filter);
  }

  /// Puts the messages with [messageIds] into [state], returning how many
  /// changed.
  ///
  /// For an explicit selection, for example archiving the messages a user
  /// picked. IDs this device has no message for, including another company's,
  /// are ignored and not counted, and a repeated ID counts once. A message
  /// already in [state] is not changed or counted, so repeating the call
  /// returns 0. An empty list returns 0 and emits no change.
  ///
  /// [inboxChanged] listeners fire once per call, and not at all when nothing
  /// changed. The state is local to this device, like
  /// [updateInboxMessageState]. Throws [KlaviyoInboxException] when the native
  /// store fails.
  Future<int> updateInboxMessageStatesByIds(
    InboxMessageStateChange state,
    List<String> messageIds,
  ) async {
    return _nativeWrapper.updateInboxMessageStatesByIds(state, messageIds);
  }

  /// Remove every message this device has for the current company, returning
  /// how many were removed.
  ///
  /// This is a local delete, not a server-side unsubscribe or a suppression:
  /// the messages are gone from this device's store only, and messages for
  /// other companies on the device are left alone.
  ///
  /// It does not replace the clear on a profile reset: [resetProfile]
  /// already clears the inbox in full on both platforms, for every company, so
  /// one profile's messages are never shown to the next.
  ///
  /// [types] removes only messages of those types and leaves the rest. Null,
  /// the default, removes every type; an empty set removes nothing.
  ///
  /// [inboxChanged] listeners fire once, and not at all when there was nothing
  /// to remove. Throws [KlaviyoInboxException] when the native store fails.
  Future<int> clearInbox({Set<InboxMessageType>? types}) async {
    return _nativeWrapper.clearInbox(types: types);
  }

  /// Register a synchronous gate to decide whether a form should display.
  ///
  /// Return true to allow the form or false to block it. A new handler replaces
  /// the previous one. Without a handler, forms continue to display normally.
  Future<void> registerFormWillDisplayHandler(
    bool Function(FormWillDisplay) handler,
  ) =>
      _nativeWrapper.registerFormWillDisplayHandler(handler);

  /// Remove the gate previously set by [registerFormWillDisplayHandler].
  Future<void> unregisterFormWillDisplayHandler() =>
      _nativeWrapper.unregisterFormWillDisplayHandler();

  /// Private methods
  void _ensureInitialized() {
    if (!_isInitialized) {
      throw const KlaviyoException(
        'SDK not initialized. Call initialize() first.',
      );
    }
  }

  /// Unregisters the auth token provider, if one is registered.
  ///
  /// Event streams stay open, so the SDK keeps working after this call.
  @Deprecated('No longer needed. Will be removed in 1.0.')
  void dispose() {
    if (_authTokenProvider != null) {
      _authTokenProvider = null;
      // dispose() is synchronous; fire-and-forget the native unregister.
      _nativeWrapper.unregisterAuthTokenProvider().catchError((Object e) {
        _logger.warning(
          'Failed to unregister auth token provider on dispose: $e',
        );
      });
    }
  }
}
