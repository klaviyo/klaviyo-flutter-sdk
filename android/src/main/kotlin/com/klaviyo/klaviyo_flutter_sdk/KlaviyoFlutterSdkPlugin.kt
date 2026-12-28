package com.klaviyo.klaviyo_flutter_sdk

import android.app.Activity
import android.app.Application
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.annotation.NonNull
import androidx.annotation.VisibleForTesting
import com.google.firebase.messaging.FirebaseMessaging
import com.klaviyo.analytics.AuthTokenProvider
import com.klaviyo.analytics.Klaviyo
import com.klaviyo.analytics.Klaviyo.isKlaviyoNotificationIntent
import com.klaviyo.analytics.model.Event
import com.klaviyo.analytics.model.EventKey
import com.klaviyo.analytics.model.EventMetric
import com.klaviyo.analytics.model.Profile
import com.klaviyo.analytics.model.ProfileKey
import com.klaviyo.analytics.model.Subscription
import com.klaviyo.core.Constants
import com.klaviyo.core.MissingKlaviyoModule
import com.klaviyo.core.Registry
import com.klaviyo.core.config.Config
import com.klaviyo.core.config.Log
import com.klaviyo.core.config.hasManifestKey
import com.klaviyo.core.utils.AdvancedAPI
import com.klaviyo.forms.FormLifecycleEvent
import com.klaviyo.forms.FormsProvider
import com.klaviyo.forms.InAppFormsConfig
import com.klaviyo.forms.InAppFormsFailureHandler
import com.klaviyo.forms.endFormsPreview
import com.klaviyo.forms.handleFormsPreviewLink
import com.klaviyo.forms.openForm
import com.klaviyo.forms.registerForInAppForms
import com.klaviyo.forms.registerFormDisplayBridgeHandler
import com.klaviyo.forms.registerFormLifecycleHandler
import com.klaviyo.forms.startFormsPreview
import com.klaviyo.forms.unregisterFormLifecycleHandler
import com.klaviyo.forms.unregisterFormWillDisplayHandler
import com.klaviyo.forms.unregisterFromInAppForms
import com.klaviyo.location.LocationManager
import com.klaviyo.location.registerGeofencing
import com.klaviyo.location.unregisterGeofencing
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import java.lang.ref.WeakReference
import java.net.SocketException
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.time.Duration
import kotlin.time.Duration.Companion.INFINITE
import kotlin.time.Duration.Companion.seconds

class KlaviyoFlutterSdkPlugin :
    FlutterPlugin,
    MethodCallHandler,
    ActivityAware {
    private lateinit var channel: MethodChannel
    private lateinit var eventChannel: EventChannel
    private var eventSink: EventChannel.EventSink? = null
    private var eventStreamCancelled = false

    // The `push_notification_opened` payload for the tap that launched or relaunched the
    // app from a killed state; read by getInitialPushNotification. Not cleared by onListen.
    internal var initialPushNotification: Map<String, Any?>? = null
        private set
    private var launchIntentHandled = false
    private var firstResumeOccurred = false
    private var lifecycleCallbacks: Application.ActivityLifecycleCallbacks? = null

    private lateinit var applicationContext: android.content.Context
    private var activity: Activity? = null
    private var formsEpoch: String? = null
    private var formsListenerEpoch: String? = null

    private fun clearFormsRegistration() {
        formsEpoch = null
        if (formsOwner?.get() === this) formsOwner = null
    }

    // True from onAttachedToActivity until onDetachedFromActivity, including across
    // configuration changes.
    private var attachedToActivity = false

    /**
     * True when this instance belongs to the headless engine started by
     * [BackgroundPushDataExecutor]. A headless instance never claims [instance]
     * and never consumes [cachedSilentPush].
     */
    private var isHeadless = false
    private var backgroundChannel: MethodChannel? = null

    /** Set once Dart calls `registerBackgroundPushDataHandler` on this engine. */
    @Volatile
    private var isBackgroundHandlerAttached = false

    /** True when Dart on this engine has registered a background push data handler. */
    internal val hasBackgroundHandler: Boolean
        get() = isBackgroundHandlerAttached

    /**
     * Pending auth token requests keyed by correlation ID. The native SDK
     * invokes the provider on a background dispatcher and hands us an
     * [AuthTokenProvider.Callback] to complete once the Dart side responds via
     * `respondToAuthTokenRequest`. Each entry is tagged with the registration
     * [PendingAuthRequest.generation] it belongs to. The token itself is never
     * logged here; all token logging happens in the native SDK.
     */
    private val pendingAuthCallbacks = ConcurrentHashMap<String, PendingAuthRequest>()

    /**
     * Monotonic registration generation, bumped on every register and
     * unregister (both on the main/method-channel thread). A pending request
     * carries the generation captured when its provider was registered; if that
     * no longer matches [authTokenGeneration] at response time, the provider was
     * torn down or replaced while the request was in flight, and the request is
     * failed rather than answered with a different registration's token.
     */
    private var authTokenGeneration = 0

    private data class PendingAuthRequest(
        val callback: AuthTokenProvider.Callback,
        val generation: Int,
    )

    companion object {
        private var formsOwner: WeakReference<KlaviyoFlutterSdkPlugin>? = null
        private var displayGateOwner: WeakReference<KlaviyoFlutterSdkPlugin>? = null
        private val formsFailureForwarder =
            InAppFormsFailureHandler {
                val ownerReference = formsOwner
                val epoch = ownerReference?.get()?.formsEpoch
                if (epoch != null) {
                    Handler(Looper.getMainLooper()).post {
                        ownerReference.get()?.let { owner ->
                            if (formsOwner?.get() === owner && owner.formsEpoch == epoch) {
                                owner.eventSink?.success(mapOf("type" to "_forms_failure", "formsEpoch" to epoch))
                            }
                        }
                    }
                }
            }

        private var authTokenProviderOwner: KlaviyoFlutterSdkPlugin? = null

        private const val TAG = "KlaviyoFlutter"
        private const val INFINITE_TIMEOUT_SENTINEL = -1

        // The Android SDK has no boolean logging toggle, only a log level, so
        // the cross-platform setLoggingEnabled maps to Level.None. Remember the
        // level in effect before disabling so re-enabling can restore it.
        // Process-wide (companion) to match Registry.log.logLevel's lifetime —
        // an engine re-attach recreates the plugin instance but not the process.
        private var logLevelBeforeDisabled: Log.Level? = null

        // Static reference so KlaviyoFlutterPushService (which runs in a separate
        // Android service lifecycle) can forward silent push data to the active
        // plugin instance. Mirrors iOS's KlaviyoFlutterSdkPlugin.shared pattern.
        @Volatile
        internal var instance: KlaviyoFlutterSdkPlugin? = null

        // Most recent push token, silent push, push open and push action that arrived
        // while no engine was listening; replayed to the primary engine once it listens.
        // One slot each, matching iOS.
        @Volatile
        private var cachedPushToken: Map<String, Any?>? = null

        @Volatile
        private var cachedSilentPush: Map<String, Any?>? = null

        @Volatile
        private var cachedOpenedNotification: Map<String, Any?>? = null

        @Volatile
        private var cachedPushAction: Map<String, Any?>? = null

        // Plugin instances whose engine is currently attached, in attach order.
        // Mutated only from engine attach/detach on the main thread.
        private val activePlugins = LinkedHashSet<KlaviyoFlutterSdkPlugin>()

        // Primary engine: the first listening engine attached to an Activity, else the
        // first listening engine, else the first attached engine.
        // Replays held events to the primary engine when it is listening.
        private fun selectInstance() {
            instance = activePlugins.firstOrNull { it.eventSink != null && it.attachedToActivity }
                ?: activePlugins.firstOrNull { it.eventSink != null }
                ?: activePlugins.firstOrNull()
            if (!waitingForUi()) instance?.eventSink?.let { replayCachedEvents(it) }
        }

        // The inbox listener is process-wide and delivers to the primary engine,
        // so it stays while any engine is still listening.
        private fun unregisterInboxObserverIfUnused() {
            if (activePlugins.none { it.eventSink != null }) {
                InboxBridge.unregisterChangeObserver()
            }
        }

        private fun waitingForUi(): Boolean =
            instance?.attachedToActivity != true && activePlugins.any { it.attachedToActivity && !it.eventStreamCancelled }

        private fun replayCachedEvents(sink: EventChannel.EventSink) {
            cachedPushToken?.let { sink.success(it) }
            cachedPushToken = null
            cachedSilentPush?.let { sink.success(it) }
            cachedSilentPush = null
            cachedOpenedNotification?.let { sink.success(it) }
            cachedOpenedNotification = null
            cachedPushAction?.let { sink.success(it) }
            cachedPushAction = null
        }

        // Sends to the primary engine, or returns false if delivery must wait.
        private fun emitToPrimary(payload: Map<String, Any?>): Boolean {
            if (waitingForUi()) return false
            val sink = instance?.eventSink ?: return false
            sink.success(payload)
            return true
        }

        private fun emitOrCachePushAction(payload: Map<String, Any?>) {
            if (!emitToPrimary(payload)) {
                Registry.log.verbose("Flutter not ready. Caching push action event.")
                cachedPushAction = payload
            }
        }

        /**
         * Emits a `push_token_received` event for a token FCM delivered to
         * [KlaviyoFlutterPushService.onNewToken]. Callable from any thread; posts to the
         * main thread. If no engine is listening, the token is held (newest wins) and
         * replayed to the primary engine once it listens.
         */
        internal fun handleNewToken(token: String) {
            val payload =
                mapOf(
                    "type" to "push_token_received",
                    "data" to mapOf("token" to token),
                )

            Handler(Looper.getMainLooper()).post {
                if (!emitToPrimary(payload)) {
                    Registry.log.verbose("Flutter not ready. Caching push token event.")
                    cachedPushToken = payload
                }
            }
        }

        @VisibleForTesting
        internal fun resetCachedPushToken() {
            cachedPushToken = null
        }

        /** Delivers or holds a web-link tap from the native trampoline. Main thread only. */
        internal fun onWebLinkTap(
            intent: Intent,
            url: String,
        ) = emitWebLinkOpen(webLinkOpenedPayload(intent, url))

        /**
         * Builds the `push_notification_opened` event for a web-link tap, with the push payload
         * under `data` and its push-action payload from [webLinkTapPayload] under `action`.
         */
        internal fun webLinkOpenedPayload(
            intent: Intent,
            url: String,
        ): Map<String, Any?> =
            mapOf(
                "type" to "push_notification_opened",
                "data" to klaviyoExtras(intent),
                "action" to webLinkTapPayload(intent, url),
            )

        /**
         * Emits a web-link open built by [webLinkOpenedPayload] to the primary engine: the open
         * for `onPushOpened`, then its action for `onPushAction`. Each is held until an engine
         * listens. Main thread only.
         */
        @Suppress("UNCHECKED_CAST")
        private fun emitWebLinkOpen(payload: Map<String, Any?>) {
            cachedPushAction = null
            if (!emitToPrimary(payload)) {
                Registry.log.verbose("Flutter not ready. Caching notification open event.")
                cachedOpenedNotification = payload
            }
            val action = payload["action"] as? Map<String, Any?> ?: return
            if (!emitToPrimary(action)) {
                Registry.log.verbose("Flutter not ready. Caching push action event.")
                cachedPushAction = action
            }
        }

        /**
         * The Klaviyo push payload carried by [intent]'s extras, without the `com.klaviyo.`
         * prefix, so the Dart payload matches the iOS `userInfo` shape.
         */
        internal fun klaviyoExtras(intent: Intent): Map<String, Any?> {
            val extras = intent.extras ?: return emptyMap()
            return extras
                .keySet()
                .filter { it.startsWith(Constants.PACKAGE_PREFIX) }
                .associate { key ->
                    key.removePrefix(Constants.PACKAGE_PREFIX) to
                        when (val value = extras.get(key)) {
                            is String, is Int, is Long, is Double, is Boolean -> value
                            else -> value?.toString()
                        }
                }
        }

        /**
         * Maps a web-link tap to the iOS push-action payload: `push_action_button_tapped` for an
         * `open_url` button, else `push_open_web_url`.
         */
        internal fun webLinkTapPayload(
            intent: Intent,
            url: String,
        ): Map<String, Any?> {
            val buttonId =
                intent.getStringExtra(Constants.PACKAGE_PREFIX + "Button ID")
                    ?: return mapOf("type" to "push_open_web_url", "data" to mapOf("url" to url))
            val data = mutableMapOf<String, Any?>("id" to buttonId, "action" to "open_url", "url" to url)
            intent.getStringExtra(Constants.PACKAGE_PREFIX + "Button Label")?.let { data["label"] = it }
            return mapOf("type" to "push_action_button_tapped", "data" to data)
        }
    }

    override fun onAttachedToEngine(
        @NonNull flutterPluginBinding: FlutterPlugin.FlutterPluginBinding,
    ) {
        isHeadless = BackgroundPushDataExecutor.isCreatingEngine
        if (!isHeadless) {
            activePlugins.add(this)
            selectInstance()
        }
        applicationContext = flutterPluginBinding.applicationContext
        if (!isHeadless) {
            backgroundChannel = MethodChannel(flutterPluginBinding.binaryMessenger, "klaviyo_sdk_background")
        }
        channel = MethodChannel(flutterPluginBinding.binaryMessenger, "klaviyo_sdk")
        channel.setMethodCallHandler(this)

        eventChannel = EventChannel(flutterPluginBinding.binaryMessenger, "klaviyo_events")
        eventChannel.setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(
                    arguments: Any?,
                    events: EventChannel.EventSink?,
                ) {
                    if (isHeadless) {
                        eventSink = events
                    } else {
                        attachEventSink(events)
                    }
                    formsListenerEpoch = (arguments as? Map<*, *>)?.get("listenerEpoch") as? String
                    formsListenerEpoch?.let { epoch ->
                        events?.success(
                            mapOf(
                                "type" to "_forms_listener_ready",
                                "listenerEpoch" to epoch,
                            ),
                        )
                    }
                }

                override fun onCancel(arguments: Any?) {
                    clearFormsRegistration()
                    formsListenerEpoch = null
                    eventSink = null
                    eventStreamCancelled = true
                    selectInstance()
                    // Stop collecting the native inbox signal once no engine is
                    // listening, so the listener does not outlive the engines.
                    unregisterInboxObserverIfUnused()
                    // The Dart side keeps a permanent auth-event listener, so this
                    // fires at engine teardown. Tear the auth bridge down here too
                    // (parity with iOS onCancel) so in-flight requests fail promptly
                    // instead of waiting for onDetachedFromEngine or the SDK timeout.
                    tearDownAuthTokenProvider("Flutter event stream cancelled")
                }
            },
        )

        observeFirstResume()
    }

    private fun applicationOrNull(): Application? = applicationContext as? Application

    private fun unregisterFirstResumeObserver() {
        val callbacks = lifecycleCallbacks ?: return
        lifecycleCallbacks = null
        applicationOrNull()?.unregisterActivityLifecycleCallbacks(callbacks)
    }

    private fun observeFirstResume() {
        if (lifecycleCallbacks != null || firstResumeOccurred) return
        val application = applicationOrNull() ?: return
        val callbacks =
            object : Application.ActivityLifecycleCallbacks {
                override fun onActivityResumed(activity: Activity) {
                    firstResumeOccurred = true
                    application.unregisterActivityLifecycleCallbacks(this)
                    lifecycleCallbacks = null
                }

                override fun onActivityCreated(
                    activity: Activity,
                    savedInstanceState: Bundle?,
                ) = Unit

                override fun onActivityStarted(activity: Activity) = Unit

                override fun onActivityPaused(activity: Activity) = Unit

                override fun onActivityStopped(activity: Activity) = Unit

                override fun onActivitySaveInstanceState(
                    activity: Activity,
                    outState: Bundle,
                ) = Unit

                override fun onActivityDestroyed(activity: Activity) = Unit
            }
        lifecycleCallbacks = callbacks
        application.registerActivityLifecycleCallbacks(callbacks)
    }

    internal fun attachEventSink(events: EventChannel.EventSink?) {
        eventSink = events
        eventStreamCancelled = false
        selectInstance()
        // Inbox invalidation is best-effort and payload-free: each native change
        // becomes one `inbox_changed` event. No caching — a missed change is
        // covered by the consumer's fetch-on-startup and fetch-on-resume.
        //
        // The bridge collects the native signal off the main thread (so no store
        // work lands here) and invokes this on the main thread, so the sink is
        // touched only from the main thread.
        InboxBridge.registerChangeObserver {
            instance?.eventSink?.success(mapOf("type" to "inbox_changed"))
        }
    }

    override fun onMethodCall(
        @NonNull call: MethodCall,
        @NonNull result: Result,
    ) {
        when (call.method) {
            "initialize" -> {
                val apiKey = call.argument<String>("apiKey")

                try {
                    // Initialize Klaviyo SDK
                    Klaviyo.initialize(apiKey!!, applicationContext)
                    BackgroundPushDataStore.saveApiKey(applicationContext, apiKey)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("INIT_ERROR", "Failed to initialize Klaviyo", e.message)
                }
            }

            "setProfile" -> {
                val profileJson = call.argument<Map<String, Any>>("profile")
                try {
                    // Build properties map for custom fields
                    val properties = mutableMapOf<ProfileKey, java.io.Serializable>()
                    (profileJson?.get("first_name") as? String)?.let { properties[ProfileKey.FIRST_NAME] = it }
                    (profileJson?.get("last_name") as? String)?.let { properties[ProfileKey.LAST_NAME] = it }
                    (profileJson?.get("organization") as? String)?.let { properties[ProfileKey.ORGANIZATION] = it }
                    (profileJson?.get("title") as? String)?.let { properties[ProfileKey.TITLE] = it }
                    (profileJson?.get("image") as? String)?.let { properties[ProfileKey.IMAGE] = it }

                    // Add location properties if present
                    (profileJson?.get("location") as? Map<String, Any>)?.let { locationData ->
                        (locationData["address1"] as? String)?.let { properties[ProfileKey.ADDRESS1] = it }
                        (locationData["address2"] as? String)?.let { properties[ProfileKey.ADDRESS2] = it }
                        (locationData["city"] as? String)?.let { properties[ProfileKey.CITY] = it }
                        (locationData["country"] as? String)?.let { properties[ProfileKey.COUNTRY] = it }
                        (locationData["region"] as? String)?.let { properties[ProfileKey.REGION] = it }
                        (locationData["zip"] as? String)?.let { properties[ProfileKey.ZIP] = it }
                        (locationData["latitude"] as? Number)?.let { properties[ProfileKey.LATITUDE] = it.toDouble() }
                        (locationData["longitude"] as? Number)?.let { properties[ProfileKey.LONGITUDE] = it.toDouble() }
                        (locationData["timezone"] as? String)?.let { properties[ProfileKey.TIMEZONE] = it }
                    }

                    // Add any custom properties from the properties field
                    (profileJson?.get("properties") as? Map<String, Any>)?.forEach { (key, value) ->
                        if (value is java.io.Serializable) {
                            properties[ProfileKey.CUSTOM(key)] = value
                        }
                    }

                    val profile =
                        Profile(
                            externalId = profileJson?.get("external_id") as? String,
                            email = profileJson?.get("email") as? String,
                            phoneNumber = profileJson?.get("phone_number") as? String,
                            properties = properties.toMap(),
                        )

                    Klaviyo.setProfile(profile)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("PROFILE_ERROR", "Failed to set profile", e.message)
                }
            }

            "setEmail" -> {
                val email = call.argument<String>("email")
                try {
                    Klaviyo.setEmail(email!!)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("EMAIL_ERROR", "Failed to set email", e.message)
                }
            }

            "setPhoneNumber" -> {
                val phoneNumber = call.argument<String>("phoneNumber")
                try {
                    Klaviyo.setPhoneNumber(phoneNumber!!)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("PHONE_ERROR", "Failed to set phone number", e.message)
                }
            }

            "setExternalId" -> {
                val externalId = call.argument<String>("externalId")
                try {
                    Klaviyo.setExternalId(externalId!!)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("EXTERNAL_ID_ERROR", "Failed to set external ID", e.message)
                }
            }

            "getEmail" -> {
                try {
                    val email = Klaviyo.getEmail()
                    result.success(email)
                } catch (e: Exception) {
                    result.error("EMAIL_ERROR", "Failed to get email", e.message)
                }
            }

            "getPhoneNumber" -> {
                try {
                    val phoneNumber = Klaviyo.getPhoneNumber()
                    result.success(phoneNumber)
                } catch (e: Exception) {
                    result.error("PHONE_ERROR", "Failed to get phone number", e.message)
                }
            }

            "getExternalId" -> {
                try {
                    val externalId = Klaviyo.getExternalId()
                    result.success(externalId)
                } catch (e: Exception) {
                    result.error("EXTERNAL_ID_ERROR", "Failed to get external ID", e.message)
                }
            }

            "setProfileProperties" -> {
                val properties = call.argument<Map<String, Any>>("properties")
                try {
                    // Set each property individually using setProfileAttribute
                    properties?.forEach { (key, value) ->
                        if (value is java.io.Serializable) {
                            Klaviyo.setProfileAttribute(ProfileKey.CUSTOM(key), value)
                        }
                    }
                    result.success(null)
                } catch (e: Exception) {
                    result.error("PROPERTIES_ERROR", "Failed to set profile properties", e.message)
                }
            }

            "trackEvent" -> {
                val eventJson = call.argument<Map<String, Any>>("event")
                try {
                    val eventName = eventJson?.get("name") as String
                    var event = Event(EventMetric.CUSTOM(eventName))

                    // Add properties if provided
                    (eventJson?.get("properties") as? Map<String, Any>)?.forEach { (key, value) ->
                        if (value is java.io.Serializable) {
                            event = event.setProperty(EventKey.CUSTOM(key), value)
                        }
                    }

                    // Add value if provided
                    (eventJson?.get("value") as? Number)?.let { value ->
                        event = event.setValue(value.toDouble())
                    }

                    // Add valueCurrency if provided
                    (eventJson?.get("value_currency") as? String)?.let { valueCurrency ->
                        event = event.setValueCurrency(valueCurrency)
                    }

                    // Add uniqueId if provided
                    (eventJson?.get("unique_id") as? String)?.let { uniqueId ->
                        event = event.setUniqueId(uniqueId)
                    }

                    Klaviyo.createEvent(event)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("TRACK_ERROR", "Failed to track event", e.message)
                }
            }

            "createSubscription" -> {
                val subscriptionJson = call.argument<Map<String, Any>>("subscription")
                val listId = subscriptionJson?.get("listId") as? String

                if (subscriptionJson == null || listId.isNullOrBlank()) {
                    Registry.log.warning("Attempted to create subscription without a list ID")
                    result.error(
                        "SUBSCRIPTION_ERROR",
                        "Subscription listId cannot be null or empty",
                        null,
                    )
                    return
                }

                try {
                    val customSource = subscriptionJson["customSource"] as? String
                    val channelsJson = subscriptionJson["channels"] as? Map<*, *>

                    // An absent channels key means "all available marketing" - the broad grant is
                    // only reachable through the named factory on both this SDK and Dart.
                    val subscription =
                        if (channelsJson == null) {
                            Subscription.allAvailableMarketing(listId, customSource)
                        } else {
                            Subscription(listId, parseSubscriptionChannels(channelsJson), customSource)
                        }

                    Klaviyo.createSubscription(subscription)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("SUBSCRIPTION_ERROR", "Failed to create subscription", e.message)
                }
            }

            "setPushToken" -> {
                val token = call.argument<String>("token")

                // Validate token is not null or blank
                if (token.isNullOrBlank()) {
                    Registry.log.warning("Attempted to set null or empty push token")
                    result.error(
                        "INVALID_TOKEN",
                        "Push token cannot be null or empty",
                        mapOf("token" to token),
                    )
                    return
                }

                // Forward token to Klaviyo SDK
                // setPushToken() uses safeApply which catches exceptions internally - it never throws
                Klaviyo.setPushToken(token)
                result.success(null)
            }

            "getPushToken" -> {
                val token = Klaviyo.getPushToken()
                result.success(token)
            }

            "registerForPushNotifications" -> {
                // Fetch the FCM token and register it with Klaviyo.
                // Return result immediately to match iOS behavior, where
                // registerForRemoteNotifications() is fire-and-forget and
                // the outcome arrives asynchronously via the event channel.
                try {
                    FirebaseMessaging
                        .getInstance()
                        .token
                        .addOnSuccessListener { token ->
                            Registry.log.verbose("FCM token received")

                            // Set the token in Klaviyo SDK
                            Klaviyo.setPushToken(token)

                            // Emit the token via EventChannel
                            eventSink?.success(
                                mapOf(
                                    "type" to "push_token_received",
                                    "data" to mapOf("token" to token),
                                ),
                            )
                        }.addOnFailureListener { exception ->
                            Registry.log.error("Failed to get FCM token: ${exception.message}", exception)

                            // Emit error via EventChannel
                            eventSink?.success(
                                mapOf(
                                    "type" to "push_token_error",
                                    "data" to mapOf("error" to (exception.message ?: "Unknown error")),
                                ),
                            )
                        }
                } catch (e: Exception) {
                    Registry.log.error("Error registering for push notifications: ${e.message}", e)

                    eventSink?.success(
                        mapOf(
                            "type" to "push_token_error",
                            "data" to mapOf("error" to (e.message ?: "Unknown error")),
                        ),
                    )
                }

                result.success(null)
            }

            "registerForInAppForms" -> {
                if (eventSink == null || formsListenerEpoch == null ||
                    call.argument<String>("listenerEpoch") != formsListenerEpoch
                ) {
                    result.error("FORMS_EVENT_LISTENER_UNAVAILABLE", "Forms event listener is not attached", null)
                    return
                }
                try {
                    val configuration = call.argument<Map<String, Any>>("configuration")
                    formsEpoch = call.argument<String>("formsEpoch")

                    val sessionTimeout: Duration =
                        when (val timeout = configuration?.get("sessionTimeoutDuration") as? Int) {
                            null -> {
                                InAppFormsConfig.DEFAULT_SESSION_TIMEOUT.also {
                                    Registry.log.warning(
                                        "No session timeout included - defaulting to ${InAppFormsConfig.DEFAULT_SESSION_TIMEOUT}",
                                    )
                                }
                            }

                            INFINITE_TIMEOUT_SENTINEL -> {
                                INFINITE
                            }

                            else -> {
                                timeout.seconds
                            }
                        }

                    Klaviyo.registerForInAppForms(
                        InAppFormsConfig(
                            sessionTimeoutDuration = sessionTimeout,
                            loadTimeout = (configuration?.get("loadTimeout") as? Number)?.toDouble()?.seconds,
                            eventReplayWindow =
                                (configuration?.get("eventReplayWindow") as? Number)?.toDouble()?.seconds
                                    ?: InAppFormsConfig.DEFAULT_EVENT_REPLAY_WINDOW,
                            onFailure = formsFailureForwarder,
                        ),
                    )

                    if (formsOwner?.get() !== this) formsOwner = WeakReference(this)

                    // Unregister any existing handler to prevent duplicates
                    Klaviyo.unregisterFormLifecycleHandler()

                    // Register form lifecycle handler
                    Klaviyo.registerFormLifecycleHandler { event ->
                        val data =
                            mutableMapOf<String, Any>(
                                "formId" to event.formId,
                                "formName" to event.formName,
                            )

                        when (event) {
                            is FormLifecycleEvent.FormShown -> {
                                data["event"] = "formShown"
                            }

                            is FormLifecycleEvent.FormDismissed -> {
                                data["event"] = "formDismissed"
                            }

                            is FormLifecycleEvent.FormCtaClicked -> {
                                data["event"] = "formCtaClicked"
                                data["buttonLabel"] = event.buttonLabel
                                data["deepLinkUrl"] = event.deepLinkUrl.toString()
                            }
                        }

                        Handler(Looper.getMainLooper()).post {
                            instance?.eventSink?.success(
                                mapOf(
                                    "type" to "form_lifecycle_event",
                                    "data" to data,
                                ),
                            )
                        }
                    }

                    result.success(null)
                } catch (e: MissingKlaviyoModule) {
                    Registry.log.error("Forms not available: forms module not included", e)
                    result.error("FORMS_NOT_AVAILABLE", e.message, null)
                } catch (e: Exception) {
                    result.error("FORMS_ERROR", "Failed to register for in-app forms", e.message)
                }
            }

            "registerFormWillDisplayHandler" -> {
                try {
                    registerDisplayGate()
                    result.success(null)
                } catch (e: MissingKlaviyoModule) {
                    result.error("FORMS_NOT_AVAILABLE", e.message, null)
                } catch (e: Exception) {
                    result.error("FORMS_ERROR", "Failed to register form display handler", e.message)
                }
            }

            "unregisterFormWillDisplayHandler" -> {
                clearDisplayGate()
                result.success(null)
            }

            "startFormsPreview" -> {
                try {
                    val token = call.argument<String>("token")
                    if (token == null) {
                        result.error("INVALID_ARGUMENTS", "A forms preview token is required", null)
                    } else {
                        Klaviyo.startFormsPreview(token)
                        result.success(null)
                    }
                } catch (e: MissingKlaviyoModule) {
                    Registry.log.error("Forms not available: forms module not included", e)
                    result.error("FORMS_NOT_AVAILABLE", e.message, null)
                } catch (e: Exception) {
                    result.error("FORMS_ERROR", "Failed to start the forms preview", null)
                }
            }

            "handleFormsPreviewLink" -> {
                try {
                    val url = call.argument<String>("url")
                    if (url == null) {
                        result.error("INVALID_ARGUMENTS", "A forms preview link URL is required", null)
                    } else {
                        result.success(Klaviyo.handleFormsPreviewLink(Uri.parse(url)))
                    }
                } catch (e: MissingKlaviyoModule) {
                    Registry.log.error("Forms not available: forms module not included", e)
                    result.error("FORMS_NOT_AVAILABLE", e.message, null)
                } catch (e: Exception) {
                    result.error("FORMS_ERROR", "Failed to handle the forms preview link", null)
                }
            }

            "endFormsPreview" -> {
                try {
                    Klaviyo.endFormsPreview()
                    result.success(null)
                } catch (e: MissingKlaviyoModule) {
                    Registry.log.error("Forms not available: forms module not included", e)
                    result.error("FORMS_NOT_AVAILABLE", e.message, null)
                } catch (e: Exception) {
                    result.error("FORMS_ERROR", "Failed to end the forms preview", null)
                }
            }

            "openForm" -> {
                val formId = call.argument<String>("formId")
                if (formId == null) {
                    result.error("INVALID_ARGUMENT", "formId is required", null)
                    return
                }
                try {
                    Klaviyo.openForm(formId)
                    result.success(null)
                } catch (e: MissingKlaviyoModule) {
                    Registry.log.error("Forms not available: forms module not included", e)
                    result.error("FORMS_NOT_AVAILABLE", e.message, null)
                } catch (e: Exception) {
                    result.error("FORMS_ERROR", "Failed to request form opening", e.message)
                }
            }

            "unregisterFromInAppForms" -> {
                formsOwner?.get()?.clearFormsRegistration()
                clearFormsRegistration()
                try {
                    Klaviyo.unregisterFormLifecycleHandler()
                    Klaviyo.unregisterFromInAppForms()
                    result.success(null)
                } catch (e: MissingKlaviyoModule) {
                    Registry.log.error("Forms not available: forms module not included", e)
                    result.error("FORMS_NOT_AVAILABLE", e.message, null)
                } catch (e: Exception) {
                    result.error("FORMS_ERROR", "Failed to unregister from in-app forms", e.message)
                }
            }

            "registerGeofencing" -> {
                try {
                    Klaviyo.registerGeofencing()
                    result.success(null)
                } catch (e: MissingKlaviyoModule) {
                    Registry.log.error("Geofencing not available: location module not included", e)
                    result.error(
                        "GEOFENCING_NOT_AVAILABLE",
                        "Geofencing requires the full location module. Add 'klaviyoIncludeLocation=true' to gradle.properties",
                        e.message,
                    )
                } catch (e: Exception) {
                    Registry.log.error("Failed to register for geofencing: ${e.message}", e)
                    result.error("GEOFENCING_ERROR", "Failed to register for geofencing", e.message)
                }
            }

            "unregisterGeofencing" -> {
                try {
                    Klaviyo.unregisterGeofencing()
                    result.success(null)
                } catch (e: MissingKlaviyoModule) {
                    Registry.log.error("Geofencing not available: location module not included", e)
                    result.error(
                        "GEOFENCING_NOT_AVAILABLE",
                        "Geofencing requires the full location module. Add 'klaviyoIncludeLocation=true' to gradle.properties",
                        e.message,
                    )
                } catch (e: Exception) {
                    Registry.log.error("Failed to unregister from geofencing: ${e.message}", e)
                    result.error("GEOFENCING_ERROR", "Failed to unregister from geofencing", e.message)
                }
            }

            "getCurrentGeofences" -> {
                try {
                    val locationManager = Registry.getOrNull<LocationManager>()

                    if (locationManager == null) {
                        Registry.log.error("Geofencing not available: location module not included")
                        result.error(
                            "GEOFENCING_NOT_AVAILABLE",
                            "Geofencing requires the full location module. Add 'klaviyoIncludeLocation=true' to gradle.properties",
                            null,
                        )
                        return
                    }

                    // Follow the same pattern as React Native SDK
                    // Note: in the future, we may be storing more fences than we are observing
                    val geofencesArray = mutableListOf<Map<String, Any>>()

                    locationManager.getStoredGeofences()?.forEach { geofence ->
                        geofencesArray.add(
                            mapOf(
                                "identifier" to geofence.id,
                                "latitude" to geofence.latitude,
                                "longitude" to geofence.longitude,
                                "radius" to geofence.radius.toDouble(),
                            ),
                        )
                    }

                    result.success(mapOf("geofences" to geofencesArray))
                } catch (e: Exception) {
                    Registry.log.error("Failed to get current geofences: ${e.message}", e)
                    result.error("GEOFENCING_ERROR", "Failed to get current geofences", e.message)
                }
            }

            "registerAuthTokenProvider" -> {
                try {
                    // Capture this registration's generation now (main thread). The
                    // lambda closes over it by value, so even though the SDK invokes
                    // the lambda on a background dispatcher, it never races on shared
                    // generation state.
                    val generation = ++authTokenGeneration
                    Klaviyo.registerAuthTokenProvider { callback ->
                        // The native SDK keeps at most one token fetch in flight, so any
                        // entries still pending when a NEW request arrives belong to a
                        // previous fetch it has already abandoned (e.g. timed out). Android's
                        // callback API gives no per-request timeout hook (unlike iOS's
                        // withTaskCancellationHandler onCancel), so this is where stale ids
                        // are reclaimed — bounding the map and honoring the "timed-out ids
                        // don't resolve" contract.
                        failAllPendingAuthCallbacks("Superseded by a newer auth token request")
                        val id = UUID.randomUUID().toString()
                        pendingAuthCallbacks[id] = PendingAuthRequest(callback, generation)
                        emitAuthTokenRequest(id)
                    }
                    authTokenProviderOwner = this
                    result.success(null)
                } catch (e: Exception) {
                    Registry.log.error("Failed to register auth token provider", e)
                    result.error("AUTH_TOKEN_ERROR", "Failed to register auth token provider", e.message)
                }
            }

            "unregisterAuthTokenProvider" -> {
                try {
                    Klaviyo.unregisterAuthTokenProvider()
                    result.success(null)
                } catch (e: Exception) {
                    Registry.log.error("Failed to unregister auth token provider", e)
                    result.error("AUTH_TOKEN_ERROR", "Failed to unregister auth token provider", e.message)
                } finally {
                    // Bump the generation so any request stored by an in-flight
                    // provider callback that races this teardown is treated as stale
                    // at response time. Then fail and drop any requests still
                    // awaiting a Dart response so no callbacks dangle.
                    authTokenProviderOwner = null
                    ++authTokenGeneration
                    failAllPendingAuthCallbacks("Auth token provider was unregistered")
                }
            }

            "respondToAuthTokenRequest" -> {
                val id = call.argument<String>("id")
                if (id == null) {
                    result.error("INVALID_ARGUMENTS", "Missing auth token request id", null)
                    return
                }

                val pending = pendingAuthCallbacks.remove(id)
                if (pending == null) {
                    // Unknown, already-resolved, or timed-out request. Nothing to do.
                    Registry.log.verbose("No pending auth token request for id $id")
                    result.success(null)
                    return
                }

                if (pending.generation != authTokenGeneration) {
                    // The provider was unregistered/replaced while this request was in
                    // flight, so it belongs to a superseded registration. Fail it
                    // rather than answer it with a different registration's token.
                    pending.callback.onFailure(
                        IllegalStateException("Auth token request superseded by re-registration"),
                    )
                    result.success(null)
                    return
                }

                val callback = pending.callback
                val jwt = call.argument<String>("jwt")
                if (jwt != null) {
                    callback.onSuccess(jwt)
                } else {
                    val message = call.argument<String>("error") ?: "Auth token provider returned no token"
                    val isConnectivityError = call.argument<Boolean>("isConnectivityError") ?: false
                    // The native SDK classifies SocketException as a connectivity failure.
                    if (isConnectivityError) {
                        callback.onFailure(SocketException(message))
                    } else {
                        callback.onFailure(Throwable(message))
                    }
                }
                result.success(null)
            }

            "setLoggingEnabled" -> {
                val enabled = call.argument<Boolean>("enabled")
                if (enabled == null) {
                    result.error("INVALID_ARGUMENTS", "Invalid arguments for setLoggingEnabled", null)
                    return
                }
                if (enabled) {
                    if (Registry.log.logLevel == Log.Level.None) {
                        Registry.log.logLevel = logLevelBeforeDisabled ?: defaultEnabledLogLevel()
                    }
                } else {
                    if (Registry.log.logLevel != Log.Level.None) {
                        logLevelBeforeDisabled = Registry.log.logLevel
                    }
                    Registry.log.logLevel = Log.Level.None
                }
                result.success(null)
            }

            "isLoggingEnabled" -> {
                result.success(Registry.log.logLevel != Log.Level.None)
            }

            "getInitialPushNotification" -> {
                result.success(initialPushNotification)
            }

            "resetProfile" -> {
                try {
                    Klaviyo.resetProfile()
                    initialPushNotification = null
                    cachedPushAction = null
                    cachedOpenedNotification = null
                    result.success(null)
                } catch (e: Exception) {
                    result.error("RESET_ERROR", "Failed to reset profile", e.message)
                }
            }

            "setBadgeCount" -> {
                // Badge count is not supported on Android in the same way as iOS
                Registry.log.verbose("setBadgeCount called - not supported on Android")
                result.success(null)
            }

            "fetchInboxPage" -> {
                // Dart sends an int as an Int or a Long by magnitude. Narrow it
                // within the Int range so a 64-bit size reaches the native 1..100
                // clamp instead of failing the cast.
                val pageSize =
                    call
                        .argument<Number>("pageSize")
                        ?.toLong()
                        ?.coerceIn(Int.MIN_VALUE.toLong(), Int.MAX_VALUE.toLong())
                        ?.toInt()
                        ?: InboxBridge.DEFAULT_PAGE_SIZE
                val cursor = call.argument<String>("cursor")
                val readFilter = call.argument<String>("readFilter")
                val archiveFilter = call.argument<String>("archiveFilter")
                if (rejectNonListTypes(call, result)) return
                val types = call.argument<Any>("types") as? List<*>
                deliverInboxResult(result) { done ->
                    InboxBridge.fetchPage(
                        pageSize = pageSize,
                        cursor = cursor,
                        readFilter = readFilter,
                        archiveFilter = archiveFilter,
                        types = types,
                        onResult = done,
                    )
                }
            }

            "fetchInboxUnreadCount" -> {
                if (rejectNonListTypes(call, result)) return
                val types = call.argument<Any>("types") as? List<*>
                deliverInboxResult(result) { done ->
                    InboxBridge.fetchUnreadCount(types, done)
                }
            }

            "updateInboxMessageState" -> {
                val messageId = call.argument<String>("messageId")
                val state = call.argument<String>("state")
                if (messageId == null || state == null) {
                    result.error(
                        "INVALID_ARGUMENTS",
                        "An inbox message id and state are required",
                        null,
                    )
                    return
                }
                deliverInboxResult(result) { done ->
                    InboxBridge.updateMessageState(messageId, state, done)
                }
            }

            "trackInboxMessageClick" -> {
                val messageId = call.argument<String>("messageId")
                if (messageId.isNullOrBlank()) {
                    result.error(
                        "INVALID_ARGUMENTS",
                        "An inbox message id is required",
                        null,
                    )
                    return
                }
                val actionId = call.argument<String>("actionId")
                val properties = call.argument<Map<*, *>>("properties")
                deliverInboxResult(result) { done ->
                    InboxBridge.trackMessageClick(messageId, actionId, properties, done)
                }
            }

            "updateInboxMessageStates" -> {
                val state = call.argument<String>("state")
                val filter = call.argument<Map<*, *>>("filter")
                if (state == null || filter == null) {
                    result.error(
                        "INVALID_ARGUMENTS",
                        "An inbox state and filter are required",
                        null,
                    )
                    return
                }
                deliverInboxResult(result) { done ->
                    InboxBridge.updateMessageStates(state, filter, done)
                }
            }

            "updateInboxMessageStatesByIds" -> {
                val state = call.argument<String>("state")
                val messageIds = call.argument<List<String>>("messageIds")
                if (state == null || messageIds == null) {
                    result.error(
                        "INVALID_ARGUMENTS",
                        "An inbox state and message ids are required",
                        null,
                    )
                    return
                }
                deliverInboxResult(result) { done ->
                    InboxBridge.updateMessageStatesByIds(state, messageIds, done)
                }
            }

            "clearInbox" -> {
                if (rejectNonListTypes(call, result)) return
                val types = call.argument<Any>("types") as? List<*>
                deliverInboxResult(result) { done ->
                    InboxBridge.clearAll(types, done)
                }
            }

            "registerBackgroundPushDataHandler" -> {
                val dispatcherHandle = call.argument<Number>("dispatcherHandle")?.toLong()
                val handlerHandle = call.argument<Number>("handlerHandle")?.toLong()
                if (dispatcherHandle == null || handlerHandle == null) {
                    result.error("INVALID_ARGUMENTS", "Missing background push data callback handles", null)
                    return
                }
                BackgroundPushDataStore.saveHandles(applicationContext, dispatcherHandle, handlerHandle)
                isBackgroundHandlerAttached = !isHeadless
                result.success(null)
            }

            "handleUniversalTrackingLink" -> {
                val url = call.argument<String>("url")

                try {
                    if (url == null) {
                        result.error("INVALID_URL", "URL cannot be null", null)
                        return
                    }

                    if (!Registry.isRegistered<Config>()) {
                        // Before initialize(), registers the application context and API
                        // client that the native SDK needs to resolve the link.
                        Klaviyo.registerForLifecycleCallbacks(applicationContext)
                    }

                    val isKlaviyoLink = Klaviyo.handleUniversalTrackingLink(url)
                    result.success(isKlaviyoLink)
                } catch (e: Exception) {
                    result.error("DEEP_LINK_ERROR", "Failed to handle universal tracking link", e.message)
                }
            }

            else -> {
                result.notImplemented()
            }
        }
    }

    /**
     * Reports INVALID_ARGUMENTS and returns true when the call carries a
     * non-null `types` argument that is not a list. A missing or null `types`
     * is valid and means every message type.
     */
    private fun rejectNonListTypes(
        call: MethodCall,
        result: Result,
    ): Boolean {
        val raw = call.argument<Any>("types")
        if (raw == null || raw is List<*>) return false
        result.error("INVALID_ARGUMENTS", "Inbox types must be a list of strings", null)
        return true
    }

    /**
     * Runs a Mobile Inbox call and reports the outcome to Dart.
     *
     * The native inbox module does its store work off the main thread and
     * delivers each result on the main thread, so nothing here puts database
     * work on the main thread. Failures are mapped onto the Dart-facing error
     * codes inside the bridge.
     */
    private fun <T> deliverInboxResult(
        result: Result,
        call: ((InboxBridgeResult<T>) -> Unit) -> Unit,
    ) {
        call { outcome ->
            when (outcome) {
                is InboxBridgeResult.Success -> {
                    result.success(outcome.value)
                }

                is InboxBridgeResult.Failure -> {
                    result.error(outcome.code, outcome.message, null)
                }
            }
        }
    }

    /**
     * Emits an `auth_token_requested` event to Dart, resolving the event sink
     * and handling delivery failure *inside* the main-thread runnable.
     *
     * The sink is read at execution time (not when scheduling) because it can be
     * cancelled between `post()` and the runnable actually running; and
     * `EventSink.success` can throw. In either case the pending callback for
     * [id] is removed and failed here, so a request never dangles until the
     * native SDK timeout and the map never leaks. The token itself is never
     * logged — only the correlation id crosses this event.
     */
    private fun emitAuthTokenRequest(id: String) {
        Handler(Looper.getMainLooper()).post {
            val sink = eventSink
            if (sink == null) {
                pendingAuthCallbacks.remove(id)?.callback?.onFailure(
                    IllegalStateException(
                        "Unable to reach the Dart auth token provider (event sink unavailable)",
                    ),
                )
                return@post
            }
            try {
                sink.success(
                    mapOf(
                        "type" to "auth_token_requested",
                        "data" to mapOf("id" to id),
                    ),
                )
            } catch (e: Exception) {
                Registry.log.error("Failed to emit auth token request", e)
                pendingAuthCallbacks.remove(id)?.callback?.onFailure(
                    IllegalStateException("Failed to deliver auth token request to Dart", e),
                )
            }
        }
    }

    /** Fails and drops every pending auth token callback. */
    private fun failAllPendingAuthCallbacks(reason: String) {
        pendingAuthCallbacks.keys.toList().forEach { id ->
            pendingAuthCallbacks.remove(id)?.callback?.onFailure(IllegalStateException(reason))
        }
    }

    /**
     * Tears down the auth token bridge on engine teardown: unregisters the
     * provider (so the Klaviyo singleton stops invoking this plugin instance's
     * lambda), bumps the generation so any late store is treated as stale, and
     * fails any pending callbacks. Invoked from both the EventChannel [onCancel]
     * and [onDetachedFromEngine] (idempotent) so an in-flight request can't
     * dangle until the SDK timeout — parity with iOS's onCancel teardown.
     */
    private fun tearDownAuthTokenProvider(reason: String) {
        if (authTokenProviderOwner !== this) return
        try {
            Klaviyo.unregisterAuthTokenProvider()
        } catch (e: Exception) {
            Registry.log.warning("Failed to unregister auth token provider: ${e.message}")
        } finally {
            authTokenProviderOwner = null
            ++authTokenGeneration
            failAllPendingAuthCallbacks(reason)
        }
    }

    @OptIn(AdvancedAPI::class)
    private fun registerDisplayGate() {
        if (!Registry.isRegistered<FormsProvider>()) throw MissingKlaviyoModule("forms")

        val owner = WeakReference(this)
        Klaviyo.registerFormDisplayBridgeHandler { form, reply ->
            val channel = owner.get()?.channel
            if (channel == null) {
                reply.resolve(true)
                return@registerFormDisplayBridgeHandler
            }
            channel.invokeMethod(
                "formWillDisplay",
                mapOf(
                    "formId" to form.formId,
                    "formName" to form.formName,
                    "formType" to form.formType,
                ),
                object : Result {
                    override fun success(result: Any?) = reply.resolve(result != false)

                    override fun error(
                        errorCode: String,
                        errorMessage: String?,
                        errorDetails: Any?,
                    ) = reply.resolve(true)

                    override fun notImplemented() = reply.resolve(true)
                },
            )
        }
        displayGateOwner = owner
    }

    private fun clearDisplayGate() {
        if (displayGateOwner?.get() !== this) return
        Klaviyo.unregisterFormWillDisplayHandler()
        displayGateOwner = null
    }

    override fun onDetachedFromEngine(
        @NonNull binding: FlutterPlugin.FlutterPluginBinding,
    ) {
        channel.setMethodCallHandler(null)
        activePlugins.remove(this)
        clearDisplayGate()
        clearFormsRegistration()
        formsListenerEpoch = null
        eventSink?.endOfStream()
        eventChannel.setStreamHandler(null)
        eventSink = null
        backgroundChannel = null
        isBackgroundHandlerAttached = false
        selectInstance()
        unregisterFirstResumeObserver()
        // Unregister the inbox change listener once no engine is listening, so
        // the native SDK stops retaining it. onCancel normally does this
        // already; repeating it here covers an engine that detaches without
        // cancelling the stream, and is idempotent.
        unregisterInboxObserverIfUnused()
        // Unregister the auth token provider so the Klaviyo singleton stops
        // retaining (and invoking) this now-detached plugin instance's bridge
        // lambda after the engine is gone, and drain pending callbacks.
        tearDownAuthTokenProvider("Flutter engine detached")
        // The form lifecycle handler is process-wide; only remove it once no engine remains.
        if (activePlugins.isNotEmpty()) return
        try {
            Klaviyo.unregisterFormLifecycleHandler()
        } catch (_: MissingKlaviyoModule) {
            Registry.log.verbose("Forms lifecycle handler not available during cleanup: forms module not included")
        } catch (e: Exception) {
            Registry.log.warning("Unexpected error during cleanup: ${e.message}")
        }
    }

    /**
     * Forwards Klaviyo push data to the Flutter event stream as
     * `{type: 'silent_push_received', data: <RemoteMessage.data>}`.
     *
     * Called from [KlaviyoFlutterPushService] (or a host's subclass of it) on the
     * FCM background thread. Posts to the main thread before touching the EventChannel,
     * matching how the rest of the plugin emits events. If Flutter hasn't subscribed
     * yet, the event is held in memory and replayed on the next `onListen`; only the
     * most recent is kept, so a burst before subscription surfaces just the last one.
     */
    fun handleSilentPush(data: Map<String, Any?>) {
        val payload =
            mapOf(
                "type" to "silent_push_received",
                "data" to data,
            )

        Handler(Looper.getMainLooper()).post {
            if (!emitToPrimary(payload)) {
                Registry.log.verbose("Flutter not ready. Caching push data event.")
                cachedSilentPush = payload
            }
        }
    }

    /**
     * Sends background push data to the Dart handler on this plugin's engine.
     * [onComplete] runs on the main thread when the handler finishes or fails,
     * or right away if the engine detached in the meantime.
     */
    internal fun dispatchBackgroundPushData(
        data: Map<String, Any?>,
        onComplete: () -> Unit,
    ) {
        Handler(Looper.getMainLooper()).post {
            val activeChannel = backgroundChannel
            if (activeChannel == null || !isBackgroundHandlerAttached) {
                onComplete()
                return@post
            }
            activeChannel.invokeMethod(
                "handleBackgroundPushData",
                mapOf("data" to data),
                CompletionResult(onComplete),
            )
        }
    }

    // ActivityAware implementation
    @OptIn(AdvancedAPI::class)
    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        attachedToActivity = true
        selectInstance()

        Registry.lifecycleMonitor.assignCurrentActivity(binding.activity)

        // Handle the intent that launched this activity (cold start)
        val isLaunch = !launchIntentHandled
        launchIntentHandled = true
        binding.activity.intent?.let { intent ->
            handleIntent(intent, isLaunch)
        }

        // Listen for new intents (warm start)
        binding.addOnNewIntentListener { intent ->
            handleIntent(intent, isLaunchTap(intent))
            false // Return false to allow other listeners
        }
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
        selectInstance()
    }

    @OptIn(AdvancedAPI::class)
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
        attachedToActivity = true
        selectInstance()

        Registry.lifecycleMonitor.assignCurrentActivity(binding.activity)

        binding.addOnNewIntentListener { intent ->
            handleIntent(intent, isLaunchTap(intent))
            false
        }
    }

    override fun onDetachedFromActivity() {
        activity = null
        attachedToActivity = false
        selectInstance()
    }

    // Fallback when logging is enabled but no prior level was captured (e.g. it
    // was disabled via the manifest meta-data tag). Mirrors the native SDK's
    // defaults: Warning for debuggable builds, Error in release.
    private fun defaultEnabledLogLevel(): Log.Level =
        if (applicationContext.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            Log.Level.Warning
        } else {
            Log.Level.Error
        }

    /**
     * Maps the Dart channels payload onto [Subscription.Channels]. An absent channel stays null
     * (leave it untouched); an empty list stays empty, so the native SDK's own validation reports
     * it rather than this bridge silently dropping the channel.
     *
     * The Dart wire values are the lowercased enum names, so valueOf covers the mapping and throws
     * IllegalArgumentException on an unknown value, which the caller reports as SUBSCRIPTION_ERROR.
     */
    private fun parseSubscriptionChannels(json: Map<*, *>): Subscription.Channels =
        Subscription.Channels(
            email = parseConsentSet(json, "email", Subscription.Channels.Email::valueOf),
            sms = parseConsentSet(json, "sms", Subscription.Channels.Messaging::valueOf),
            whatsapp = parseConsentSet(json, "whatsapp", Subscription.Channels.Messaging::valueOf),
        )

    /**
     * Reads one channel's consent list off the Dart payload, or null when the key is absent.
     */
    private fun <T : Enum<T>> parseConsentSet(
        json: Map<*, *>,
        key: String,
        valueOf: (String) -> T,
    ): Set<T>? = (json[key] as? List<*>)?.map { valueOf((it as String).uppercase()) }?.toSet()

    /**
     * Whether a tap arriving through `onNewIntent` should be recorded as the launch tap.
     *
     * The process can be killed while its task stays in Recents. The reused Activity keeps its
     * original launcher intent, so the tap arrives before the activity's first resume.
     */
    private fun isLaunchTap(intent: Intent): Boolean =
        !firstResumeOccurred && initialPushNotification == null && intent.isKlaviyoNotificationIntent

    internal fun handleIntent(
        intent: Intent,
        isLaunch: Boolean = false,
    ) {
        try {
            // com.klaviyo.push.automatic_push_open_tracking gates only this native-backend
            // "Opened Push" tracking call, not the Dart event emission below, which stays
            // unconditional since it never reaches Klaviyo's servers.
            // unset -> no other path is active, this plugin calls it (today's default, unchanged).
            // true -> the native SDK's own trampoline mechanism already handles it; skip here to
            //   avoid duplicating the call.
            // false -> explicit opt-out; skip entirely.
            // Reads the manifest directly via Context rather than Registry.config: handlePush()
            // is safe to call before KlaviyoSDK().initialize() (it buffers to a pre-init queue),
            // but Registry.config throws MissingConfig until then, which would otherwise swallow
            // this whole handler via the catch below on a genuine cold start.
            if (!applicationContext.hasManifestKey(Constants.AUTOMATIC_PUSH_OPEN_TRACKING)) {
                Klaviyo.handlePush(intent)
            }

            // Reopening from Recents hands back the original launch intent, including
            // after process death, so it is not emitted to Dart as a new open.
            if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) {
                Registry.log.verbose("Not emitting push open for intent relaunched from history")
                return
            }

            if (intent.extras != null && intent.isKlaviyoNotificationIntent) {
                val notificationData = klaviyoExtras(intent)

                cachedPushAction = null
                val pushAction = actionButtonTapPayload(notificationData)

                val openedPayload =
                    buildMap<String, Any?> {
                        put("type", "push_notification_opened")
                        put("data", notificationData)
                        pushAction?.let { put("action", it) }
                    }
                if (isLaunch) {
                    initialPushNotification = openedPayload
                }
                emitOrCacheOpenedNotification(openedPayload)

                pushAction?.let { emitOrCachePushAction(it) }
            }
        } catch (e: Exception) {
            Registry.log.error("Error handling push: ${e.message}", e)
        }
    }

    /**
     * Builds the `push_action_button_tapped` event for an action-button tap, or
     * null if the open was not a button tap. It is sent on its own for
     * `onPushAction` and embedded as `action` in the `push_notification_opened`
     * event for `onPushOpened`.
     *
     * The native SDK only launches the host app (carrying these `Button *`
     * extras) for `deep_link` / `open_app` buttons; `open_url` buttons are
     * dispatched to an external handler by the SDK and never reach the app, so
     * they are not bridged here. The button's URL (when present) is forwarded
     * verbatim regardless of scheme — scheme handling stays in the native SDK.
     */
    private fun actionButtonTapPayload(notificationData: Map<String, Any?>): Map<String, Any?>? {
        val buttonId = notificationData["Button ID"] as? String ?: return null

        // The native SDK serializes the action as a display name; map it back to
        // the raw token shared with iOS and the Dart layer. "Open URL" is
        // intentionally absent: the SDK dispatches open_url buttons externally,
        // so they never launch the host app and never reach this code path.
        val action =
            when (notificationData["Button Action"] as? String) {
                "Open App" -> "open_app"
                "Deep Link" -> "deep_link"
                else -> return null
            }

        val data =
            mutableMapOf<String, Any?>(
                "id" to buttonId,
                "action" to action,
            )
        (notificationData["Button Label"] as? String)?.let { data["label"] = it }
        (notificationData["Button Link"] as? String)?.let { data["url"] = it }

        return mapOf(
            "type" to "push_action_button_tapped",
            "data" to data,
        )
    }

    private fun emitOrCacheOpenedNotification(payload: Map<String, Any?>) {
        if (!emitToPrimary(payload)) {
            Registry.log.verbose("Flutter not ready. Caching notification open event.")
            cachedOpenedNotification = payload
        }
    }
}
