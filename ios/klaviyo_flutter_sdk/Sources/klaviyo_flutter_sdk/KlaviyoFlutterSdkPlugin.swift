// swiftlint:disable file_length
import Flutter
#if canImport(KlaviyoForms)
@_spi(KlaviyoPrivate) import KlaviyoForms
#endif
#if canImport(KlaviyoInbox)
import KlaviyoInbox
#endif
import KlaviyoSwift
#if canImport(KlaviyoLocation)
@_spi(KlaviyoPrivate) import KlaviyoLocation
#endif
import os
import UIKit
import UserNotifications

// MARK: - Logger

extension Logger {
    private static let enabledKlaviyoFlutterSDK = Logger(
        subsystem: "com.klaviyo.flutter",
        category: "KlaviyoFlutterSDK"
    )

    /// The plugin's logger, or a disabled logger while `KlaviyoSDK().isLoggingEnabled` is false.
    static var klaviyoFlutterSDK: Logger {
        KlaviyoSDK().isLoggingEnabled ? enabledKlaviyoFlutterSDK : Logger(OSLog.disabled)
    }
}

public class KlaviyoFlutterSdkPlugin: NSObject, FlutterPlugin {
    // MARK: - Properties

    /// Singleton instance to allow the Host App's AppDelegate to forward events manually.
    public static let shared = KlaviyoFlutterSdkPlugin()

    /// Event sinks of engines whose Dart side is listening, in listen order.
    private var engineSinks: [EngineSink] = []
    private let registeredEngines = NSHashTable<EngineEventStream>.weakObjects()

    /// The primary engine receives every event: the first listening engine that
    /// has a view controller, or the first listening engine if none has one.
    private var primarySink: EngineSink? {
        engineSinks.first { $0.hasViewController() } ?? engineSinks.first
    }

    private var eventSink: FlutterEventSink? {
        primarySink?.sink
    }

    private var waitingForUI: Bool {
        primarySink?.hasViewController() != true && registeredEngines.allObjects.contains { $0.waitingForUI }
    }

    private static var didAddApplicationDelegate = false
    private var formsEpoch: String?
    private var formsOwner: ObjectIdentifier?
    private weak var displayGateOwner: EngineEventStream?
    private lazy var formsFailureForwarder: () -> Void = { [weak self] in
        guard let self, let epoch = formsEpoch, let owner = formsOwner else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, formsEpoch == epoch, formsOwner == owner else { return }
            engineSinks.first { $0.owner == owner }?.sink(["type": "_forms_failure", "formsEpoch": epoch])
        }
    }

    // Cache values to handle the race condition where the value arrives
    // before Flutter has finished initializing the EventChannel.
    private var cachedToken: [String: Any]?
    private var cachedError: [String: Any]?
    private var cachedOpenedNotification: [String: Any]?
    private var cachedSilentPush: [String: Any]?
    private var cachedPushAction: [String: Any]?

    /// The task forwarding native inbox changes to Dart, when the inbox module
    /// is in this build.
    private var inboxChangeTask: Task<Void, Never>?

    // Background push data state, used by KlaviyoFlutterSdkPlugin+BackgroundPushData.swift.
    var backgroundChannel: FlutterMethodChannel?
    var isBackgroundHandlerRegistered = false
    var pendingBackgroundPushData: BackgroundPushDataDelivery?
    var recentPushDataKeys: [(key: String, date: Date)] = []
    static let recentPushDataWindow: TimeInterval = 30
    static let recentPushDataLimit = 10

    var hasStreamListener: Bool {
        eventSink != nil
    }

    // The `push_notification_opened` payload for the tap that launched the app,
    // recorded from the first notification response delivered before the app first
    // became active. Read by getInitialPushNotification; not cleared by onListen.
    private var initialPushNotification: [String: Any]?
    private var hasBecomeActive = false
    private var launchResponseRecorded = false
    private var activationObserver: NSObjectProtocol?

    // MARK: - Flutter Plugin Registration

    public static func register(with registrar: FlutterPluginRegistrar) {
        // Use the SHARED instance to ensure the AppDelegate accesses the same object
        let instance = KlaviyoFlutterSdkPlugin.shared

        // Each engine gets its own stream handler; the shared instance routes events
        // to the primary engine. Publishing it delivers the engine's detach callback.
        let eventChannel = FlutterEventChannel(name: "klaviyo_events", binaryMessenger: registrar.messenger())
        let engineStream = EngineEventStream(registrar: registrar)
        instance.registeredEngines.add(engineStream)
        eventChannel.setStreamHandler(engineStream)
        registrar.publish(engineStream)

        engineStream.methodChannel.setMethodCallHandler { [weak engineStream] call, result in
            if call.method == "registerBackgroundPushDataHandler" {
                if let engineStream {
                    instance.registerBackgroundPushDataHandler(for: engineStream)
                }
                result(nil)
            } else {
                instance.handle(call, result: result, engine: engineStream)
            }
        }

        // Register as Application Delegate, once per process
        // This allows us to automatically intercept 'didRegisterForRemoteNotifications'
        // without requiring code in the Host App's AppDelegate.
        if !didAddApplicationDelegate {
            didAddApplicationDelegate = true
            registrar.addApplicationDelegate(instance)
        }

        // Track when the app first becomes active, to tell the launch tap apart from later taps.
        instance.observeFirstActivation()
    }

    private func registerBackgroundPushDataHandler(for engine: EngineEventStream) {
        guard backgroundChannel == nil, registeredEngines.contains(engine) else { return }
        backgroundChannel = engine.backgroundChannel
        registerBackgroundPushDataHandler()
    }

    private func observeFirstActivation() {
        if Thread.isMainThread, UIApplication.shared.applicationState == .active {
            hasBecomeActive = true
        }
        guard activationObserver == nil, !hasBecomeActive else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.hasBecomeActive = true
            if let observer = self.activationObserver {
                NotificationCenter.default.removeObserver(observer)
                self.activationObserver = nil
            }
        }
    }
}

// MARK: - Method Channel Handling

extension KlaviyoFlutterSdkPlugin {
    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        handle(call, result: result, engine: nil)
    }

    private func handle(
        _ call: FlutterMethodCall,
        result: @escaping FlutterResult,
        engine: EngineEventStream?
    ) {
        switch call.method {
        case "initialize":
            guard let args = call.arguments as? [String: Any],
                  let apiKey = args["apiKey"] as? String
            else {
                let error = FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "Invalid arguments for initialize",
                    details: nil
                )
                result(error)
                return
            }
            KlaviyoSDK().initialize(with: apiKey)
            result(nil)

        case "setProfile":
            guard let args = call.arguments as? [String: Any],
                  let profileData = args["profile"] as? [String: Any]
            else {
                result(FlutterError(code: "INVALID_ARGUMENTS", message: "Invalid profile data", details: nil))
                return
            }
            let location = parseLocation(from: profileData)
            let profile = Profile(
                email: profileData["email"] as? String,
                phoneNumber: profileData["phone_number"] as? String,
                externalId: profileData["external_id"] as? String,
                firstName: profileData["first_name"] as? String,
                lastName: profileData["last_name"] as? String,
                organization: profileData["organization"] as? String,
                title: profileData["title"] as? String,
                image: profileData["image"] as? String,
                location: location,
                properties: profileData["properties"] as? [String: Any]
            )
            KlaviyoSDK().set(profile: profile)
            result(nil)

        case "setEmail":
            guard let args = call.arguments as? [String: Any],
                  let email = args["email"] as? String
            else {
                result(FlutterError(code: "INVALID_ARGUMENTS", message: "Invalid email", details: nil))
                return
            }
            KlaviyoSDK().set(email: email)
            result(nil)

        case "setPhoneNumber":
            guard let args = call.arguments as? [String: Any],
                  let phoneNumber = args["phoneNumber"] as? String
            else {
                result(FlutterError(code: "INVALID_ARGUMENTS", message: "Invalid phone number", details: nil))
                return
            }
            KlaviyoSDK().set(phoneNumber: phoneNumber)
            result(nil)

        case "setExternalId":
            guard let args = call.arguments as? [String: Any],
                  let externalId = args["externalId"] as? String
            else {
                result(FlutterError(code: "INVALID_ARGUMENTS", message: "Invalid external ID", details: nil))
                return
            }
            KlaviyoSDK().set(externalId: externalId)
            result(nil)

        case "getEmail":
            let email = KlaviyoSDK().email
            result(email)

        case "getPhoneNumber":
            let phoneNumber = KlaviyoSDK().phoneNumber
            result(phoneNumber)

        case "getExternalId":
            let externalId = KlaviyoSDK().externalId
            result(externalId)

        case "setProfileProperties":
            guard let args = call.arguments as? [String: Any],
                  let properties = args["properties"] as? [String: Any]
            else {
                result(FlutterError(code: "INVALID_ARGUMENTS", message: "Invalid properties", details: nil))
                return
            }

            // swiftlint:disable:next identifier_name
            for (key, value) in properties {
                let profileKey = Profile.ProfileKey.from(key)
                KlaviyoSDK().set(profileAttribute: profileKey, value: value)
            }
            result(nil)

        case "trackEvent":
            guard let args = call.arguments as? [String: Any],
                  let eventData = args["event"] as? [String: Any],
                  let name = eventData["name"] as? String
            else {
                result(FlutterError(code: "INVALID_ARGUMENTS", message: "Invalid event data", details: nil))
                return
            }
            let properties = eventData["properties"] as? [String: Any] ?? [:]
            let value = eventData["value"] as? Double
            let valueCurrency = eventData["value_currency"] as? String
            let uniqueId = eventData["unique_id"] as? String
            let event = Event(
                name: .customEvent(name),
                properties: properties,
                value: value,
                valueCurrency: valueCurrency,
                uniqueId: uniqueId
            )
            KlaviyoSDK().create(event: event)
            result(nil)

        case "createSubscription":
            handleCreateSubscription(call, result: result)

        case "registerForPushNotifications":
            // iOS requires manual APNs registration trigger
            DispatchQueue.main.async {
                UIApplication.shared.registerForRemoteNotifications()
            }
            result(nil)

        case "setPushToken":
            guard let args = call.arguments as? [String: Any],
                  let token = args["token"] as? String
            else {
                result(FlutterError(code: "INVALID_ARGUMENTS", message: "Invalid push token", details: nil))
                return
            }

            guard !token.isEmpty else {
                Logger.klaviyoFlutterSDK.warning("Attempted to set empty push token")
                result(FlutterError(
                    code: "INVALID_TOKEN",
                    message: "Push token cannot be empty",
                    details: nil
                ))
                return
            }

            if let tokenData = Data(hexString: token) {
                KlaviyoSDK().set(pushToken: tokenData)
            } else {
                let error = FlutterError(
                    code: "INVALID_TOKEN_FORMAT",
                    message: "Invalid token format",
                    details: nil
                )
                result(error)
                return
            }
            result(nil)

        case "getPushToken":
            result(KlaviyoSDK().pushToken)

        case "registerForInAppForms":
            #if canImport(KlaviyoForms)
            let owner = engine.map(ObjectIdentifier.init) ?? ObjectIdentifier(self)
            registerForms(call, result: result, owner: owner)
            #else
            result(FlutterError(
                code: "FORMS_NOT_AVAILABLE",
                message: "In-App Forms requires the forms module. " +
                    "CocoaPods only: ensure KLAVIYO_INCLUDE_FORMS is not set to 'false' in your Podfile. " +
                    "Swift Package Manager builds always include forms.",
                details: nil
            ))
            #endif

        case "registerFormWillDisplayHandler":
            #if canImport(KlaviyoForms)
            guard let engine else {
                result(FlutterError(code: "FORMS_ERROR", message: "Flutter engine unavailable", details: nil))
                return
            }
            DispatchQueue.main.async {
                self.registerDisplayGate(for: engine)
                result(nil)
            }
            #else
            result(FlutterError(
                code: "FORMS_NOT_AVAILABLE",
                message: "Forms module not included",
                details: nil
            ))
            #endif

        case "unregisterFormWillDisplayHandler":
            #if canImport(KlaviyoForms)
            DispatchQueue.main.async {
                if let engine { self.clearDisplayGate(for: engine) }
                result(nil)
            }
            #else
            result(nil)
            #endif

        case "startFormsPreview":
            #if canImport(KlaviyoForms)
            guard let token = (call.arguments as? [String: Any])?["token"] as? String else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "A forms preview token is required",
                    details: nil
                ))
                return
            }
            Task { @MainActor in
                KlaviyoSDK().startFormsPreview(token)
            }
            result(nil)
            #else
            result(FlutterError(
                code: "FORMS_NOT_AVAILABLE",
                message: "In-App Forms requires the forms module. " +
                    "CocoaPods only: ensure KLAVIYO_INCLUDE_FORMS is not set to 'false' in your Podfile. " +
                    "Swift Package Manager builds always include forms.",
                details: nil
            ))
            #endif

        case "handleFormsPreviewLink":
            #if canImport(KlaviyoForms)
            guard let urlString = (call.arguments as? [String: Any])?["url"] as? String,
                  let link = URL(string: urlString)
            else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "A forms preview link URL is required",
                    details: nil
                ))
                return
            }
            Task { @MainActor in
                result(KlaviyoSDK().handleFormsPreviewLink(link))
            }
            #else
            result(FlutterError(
                code: "FORMS_NOT_AVAILABLE",
                message: "In-App Forms requires the forms module. " +
                    "CocoaPods only: ensure KLAVIYO_INCLUDE_FORMS is not set to 'false' in your Podfile. " +
                    "Swift Package Manager builds always include forms.",
                details: nil
            ))
            #endif

        case "endFormsPreview":
            #if canImport(KlaviyoForms)
            Task { @MainActor in
                KlaviyoSDK().endFormsPreview()
            }
            result(nil)
            #else
            result(FlutterError(
                code: "FORMS_NOT_AVAILABLE",
                message: "In-App Forms requires the forms module. " +
                    "CocoaPods only: ensure KLAVIYO_INCLUDE_FORMS is not set to 'false' in your Podfile. " +
                    "Swift Package Manager builds always include forms.",
                details: nil
            ))
            #endif

        case "openForm":
            guard let args = call.arguments as? [String: Any],
                  let formId = args["formId"] as? String
            else {
                result(FlutterError(code: "INVALID_ARGUMENT", message: "formId is required", details: nil))
                return
            }
            #if canImport(KlaviyoForms)
            DispatchQueue.main.async {
                KlaviyoSDK().openForm(formId)
                result(nil)
            }
            #else
            result(FlutterError(
                code: "FORMS_NOT_AVAILABLE",
                message: "In-App Forms requires the forms module. " +
                    "Ensure KLAVIYO_INCLUDE_FORMS is not set to 'false' in your Podfile.",
                details: nil
            ))
            #endif

        case "unregisterFromInAppForms":
            formsEpoch = nil
            formsOwner = nil
            #if canImport(KlaviyoForms)
            DispatchQueue.main.async {
                KlaviyoSDK().unregisterFormLifecycleHandler()
                KlaviyoSDK().unregisterFromInAppForms()
                result(nil)
            }
            #else
            result(FlutterError(
                code: "FORMS_NOT_AVAILABLE",
                message: "In-App Forms requires the forms module. " +
                    "CocoaPods only: ensure KLAVIYO_INCLUDE_FORMS is not set to 'false' in your Podfile. " +
                    "Swift Package Manager builds always include forms.",
                details: nil
            ))
            #endif

        case "registerGeofencing":
            #if canImport(KlaviyoLocation)
            Task { @MainActor in
                await KlaviyoSDK().registerGeofencing()
                result(nil)
            }
            #else
            result(FlutterError(
                code: "GEOFENCING_NOT_AVAILABLE",
                message: "Geofencing requires the location module. " +
                    "CocoaPods only: set KLAVIYO_INCLUDE_LOCATION=true in your Podfile. " +
                    "Swift Package Manager builds always include the location module.",
                details: nil
            ))
            #endif

        case "unregisterGeofencing":
            #if canImport(KlaviyoLocation)
            Task { @MainActor in
                await KlaviyoSDK().unregisterGeofencing()
                result(nil)
            }
            #else
            result(FlutterError(
                code: "GEOFENCING_NOT_AVAILABLE",
                message: "Geofencing requires the location module. " +
                    "CocoaPods only: set KLAVIYO_INCLUDE_LOCATION=true in your Podfile. " +
                    "Swift Package Manager builds always include the location module.",
                details: nil
            ))
            #endif

        case "getCurrentGeofences":
            #if canImport(KlaviyoLocation)
            Task { @MainActor in
                let geofences = await KlaviyoSDK().getCurrentGeofences()
                let geofencesArray = geofences.map { region -> [String: Any] in
                    [
                        "identifier": region.identifier,
                        "latitude": region.center.latitude,
                        "longitude": region.center.longitude,
                        "radius": region.radius
                    ]
                }
                result(["geofences": geofencesArray])
            }
            #else
            result(FlutterError(
                code: "GEOFENCING_NOT_AVAILABLE",
                message: "Geofencing requires the location module. " +
                    "CocoaPods only: set KLAVIYO_INCLUDE_LOCATION=true in your Podfile. " +
                    "Swift Package Manager builds always include the location module.",
                details: nil
            ))
            #endif

        case "setLoggingEnabled":
            handleSetLoggingEnabled(call, result: result)

        case "isLoggingEnabled":
            result(KlaviyoSDK().isLoggingEnabled)

        case "registerAuthTokenProvider":
            registerAuthTokenProvider()
            result(nil)

        case "unregisterAuthTokenProvider":
            unregisterAuthTokenProvider()
            result(nil)

        case "respondToAuthTokenRequest":
            handleRespondToAuthTokenRequest(call: call, result: result)

        case "getInitialPushNotification":
            result(initialPushNotification)

        case "resetProfile":
            KlaviyoSDK().resetProfile()
            initialPushNotification = nil
            result(nil)

        case "setBadgeCount":
            guard let args = call.arguments as? [String: Any],
                  let count = args["count"] as? Int
            else {
                result(
                    FlutterError(
                        code: "INVALID_ARGUMENTS",
                        message: "Invalid badge count argument",
                        details: nil
                    )
                )
                return
            }
            KlaviyoSDK().setBadgeCount(count)
            result(nil)

        case "fetchInboxPage":
            #if canImport(KlaviyoInbox)
            let args = call.arguments as? [String: Any]
            let pageSize = args?["pageSize"] as? Int ?? InboxQuery.defaultPageSize
            // The cursor is opaque: forward the token verbatim, never parse it.
            // Native validation is what rejects a token from another inbox or
            // one issued under different filters.
            let cursor = (args?["cursor"] as? String).map { InboxCursor(token: $0) }
            guard let readFilter = Self.inboxReadFilter(
                from: args?["readFilter"] as? String
            ) else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "Unknown inbox read filter",
                    details: nil
                ))
                return
            }
            guard let archiveFilter = Self.inboxArchiveFilter(
                from: args?["archiveFilter"] as? String
            ) else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "Unknown inbox archive filter",
                    details: nil
                ))
                return
            }
            guard case let .success(types) = Self.inboxTypes(from: args?["types"]) else {
                result(Self.invalidInboxTypesError(args?["types"]))
                return
            }
            Task { @MainActor in
                do {
                    let page = try await KlaviyoSDK().mobileInbox.fetchPage(
                        InboxQuery(
                            pageSize: pageSize,
                            cursor: cursor,
                            readFilter: readFilter,
                            archiveFilter: archiveFilter,
                            types: types
                        )
                    )
                    result(Self.bridgeMap(for: page))
                } catch {
                    result(Self.inboxError(error))
                }
            }
            #else
            result(Self.inboxUnavailableError())
            #endif

        case "fetchInboxUnreadCount":
            #if canImport(KlaviyoInbox)
            let args = call.arguments as? [String: Any]
            guard case let .success(types) = Self.inboxTypes(from: args?["types"]) else {
                result(Self.invalidInboxTypesError(args?["types"]))
                return
            }
            Task { @MainActor in
                do {
                    try await result(KlaviyoSDK().mobileInbox.fetchUnreadCount(types: types))
                } catch {
                    result(Self.inboxError(error))
                }
            }
            #else
            result(Self.inboxUnavailableError())
            #endif

        case "updateInboxMessageState":
            #if canImport(KlaviyoInbox)
            guard let args = call.arguments as? [String: Any],
                  let messageId = args["messageId"] as? String,
                  let state = args["state"] as? String
            else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "An inbox message id and state are required",
                    details: nil
                ))
                return
            }
            guard let messageState = Self.inboxMessageStateChange(from: state) else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "Unknown inbox message state: \(state)",
                    details: nil
                ))
                return
            }
            Task { @MainActor in
                do {
                    try await result(KlaviyoSDK().mobileInbox.setMessageState(messageState, for: messageId))
                } catch {
                    result(Self.inboxError(error))
                }
            }
            #else
            result(Self.inboxUnavailableError())
            #endif

        case "trackInboxMessageClick":
            #if canImport(KlaviyoInbox)
            guard let args = call.arguments as? [String: Any],
                  let messageId = args["messageId"] as? String,
                  !messageId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "An inbox message id is required",
                    details: nil
                ))
                return
            }
            let actionId = args["actionId"] as? String
            let properties = args["properties"] as? [String: Any] ?? [:]
            Task { @MainActor in
                do {
                    try await result(KlaviyoSDK().mobileInbox.trackMessageClick(
                        messageID: messageId,
                        actionID: actionId,
                        properties: properties
                    ))
                } catch {
                    result(Self.inboxError(error))
                }
            }
            #else
            result(Self.inboxUnavailableError())
            #endif

        case "updateInboxMessageStates":
            #if canImport(KlaviyoInbox)
            guard let args = call.arguments as? [String: Any],
                  let state = args["state"] as? String,
                  let filter = args["filter"] as? [String: Any]
            else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "An inbox state and filter are required",
                    details: nil
                ))
                return
            }
            guard let messageState = Self.inboxMessageStateChange(from: state) else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "Unknown inbox message state: \(state)",
                    details: nil
                ))
                return
            }
            guard let readFilter = Self.inboxReadFilter(from: filter["readFilter"] as? String),
                  let archiveFilter = Self.inboxArchiveFilter(from: filter["archiveFilter"] as? String)
            else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "Unknown inbox filter",
                    details: nil
                ))
                return
            }
            guard case let .success(types) = Self.inboxTypes(from: filter["types"]) else {
                result(Self.invalidInboxTypesError(filter["types"]))
                return
            }
            Task { @MainActor in
                do {
                    // A message already in this state is not matched, so a repeat returns 0.
                    let changed = try await KlaviyoSDK().mobileInbox.setMessageState(
                        messageState,
                        matching: InboxFilter.where(read: readFilter, archive: archiveFilter, types: types)
                    )
                    result(changed)
                } catch {
                    result(Self.inboxError(error))
                }
            }
            #else
            result(Self.inboxUnavailableError())
            #endif

        case "updateInboxMessageStatesByIds":
            #if canImport(KlaviyoInbox)
            guard let args = call.arguments as? [String: Any],
                  let state = args["state"] as? String,
                  let messageIds = args["messageIds"] as? [String]
            else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "An inbox state and message ids are required",
                    details: nil
                ))
                return
            }
            guard let messageState = Self.inboxMessageStateChange(from: state) else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "Unknown inbox message state: \(state)",
                    details: nil
                ))
                return
            }
            Task { @MainActor in
                do {
                    try await result(KlaviyoSDK().mobileInbox.setMessageState(messageState, for: messageIds))
                } catch {
                    result(Self.inboxError(error))
                }
            }
            #else
            result(Self.inboxUnavailableError())
            #endif

        case "clearInbox":
            #if canImport(KlaviyoInbox)
            let args = call.arguments as? [String: Any]
            guard case let .success(types) = Self.inboxTypes(from: args?["types"]) else {
                result(Self.invalidInboxTypesError(args?["types"]))
                return
            }
            Task { @MainActor in
                do {
                    try await result(KlaviyoSDK().mobileInbox.clearAll(types: types))
                } catch {
                    result(Self.inboxError(error))
                }
            }
            #else
            result(Self.inboxUnavailableError())
            #endif

        case "handleUniversalTrackingLink":
            guard let args = call.arguments as? [String: Any],
                  let urlString = args["url"] as? String,
                  let trackingUrl = URL(string: urlString)
            else {
                result(
                    FlutterError(
                        code: "INVALID_URL",
                        message: "URL cannot be null or invalid",
                        details: nil
                    )
                )
                return
            }

            let isKlaviyoLink = KlaviyoSDK().handleUniversalTrackingLink(trackingUrl)
            result(isKlaviyoLink)

        default:
            result(FlutterMethodNotImplemented)
        }
    }
}

// MARK: - FlutterStreamHandler (Event Channel)

extension KlaviyoFlutterSdkPlugin: FlutterStreamHandler {
    #if canImport(KlaviyoForms)
    private func registerForms(
        _ call: FlutterMethodCall,
        result: @escaping FlutterResult,
        owner: ObjectIdentifier
    ) {
        let arguments = call.arguments as? [String: Any]
        guard let listenerEpoch = arguments?["listenerEpoch"] as? String,
              engineSinks.contains(where: { $0.owner == owner && $0.listenerEpoch == listenerEpoch }) else {
            result(FlutterError(
                code: "FORMS_EVENT_LISTENER_UNAVAILABLE",
                message: "Forms event listener is not attached",
                details: nil
            ))
            return
        }
        formsEpoch = arguments?["formsEpoch"] as? String
        formsOwner = owner
        let epoch = formsEpoch
        let configuration = arguments?["configuration"] as? [String: Any]
        let sessionTimeout: TimeInterval
        if let timeout = configuration?["sessionTimeoutDuration"] as? Int, timeout == -1 {
            sessionTimeout = TimeInterval.infinity
        } else if let timeout = configuration?["sessionTimeoutDuration"] as? Int {
            sessionTimeout = TimeInterval(timeout)
        } else {
            sessionTimeout = 3600
        }
        DispatchQueue.main.async {
            guard self.formsEpoch == epoch, self.formsOwner == owner else {
                result(nil)
                return
            }
            KlaviyoSDK().registerForInAppForms(
                configuration: InAppFormsConfig(
                    sessionTimeoutDuration: sessionTimeout,
                    loadTimeout: (configuration?["loadTimeout"] as? NSNumber)?.doubleValue,
                    eventReplayWindow: (configuration?["eventReplayWindow"] as? NSNumber)?.doubleValue ?? 10,
                    onFailure: self.formsFailureForwarder
                )
            )
            self.subscribeToFormLifecycleEvents()
            result(nil)
        }
    }
    #endif

    public func onListen(
        withArguments arguments: Any?,
        eventSink events: @escaping FlutterEventSink
    ) -> FlutterError? {
        addListener(
            EngineSink(
                owner: ObjectIdentifier(self),
                sink: events,
                listenerEpoch: formsListenerEpoch(arguments)
            ) { false }
        )
        return nil
    }

    public func onCancel(withArguments arguments: Any?) -> FlutterError? {
        removeListener(ObjectIdentifier(self))
        return nil
    }

    /// Adds an engine's sink and replays cached events if it becomes the primary.
    fileprivate func addListener(_ engineSink: EngineSink) {
        engineSinks.removeAll { $0.owner == engineSink.owner }
        engineSinks.append(engineSink)
        if let listenerEpoch = engineSink.listenerEpoch {
            engineSink.sink(["type": "_forms_listener_ready", "listenerEpoch": listenerEpoch])
        }
        if primarySink?.owner == engineSink.owner {
            // Inbox invalidation is best-effort and payload-free: each native
            // change becomes one `inbox_changed` event. Nothing is cached — a
            // missed change is covered by the consumer's fetch-on-startup and
            // fetch-on-resume.
            subscribeToInboxChanges()
            replayCachedEvents(to: engineSink.sink)
        }
    }

    /// Removes an engine's sink. If it was the primary, the next engine chosen by
    /// `primarySink` takes over and the auth bridge is torn down.
    fileprivate func removeListener(_ owner: ObjectIdentifier) {
        let wasPrimary = primarySink?.owner == owner
        engineSinks.removeAll { $0.owner == owner }
        if formsOwner == owner {
            formsEpoch = nil
            formsOwner = nil
        }
        guard wasPrimary else { return }
        // Stop forwarding native inbox changes once nothing is left to deliver
        // to. While another engine still listens it becomes the primary, and
        // the subscription follows `eventSink` to it.
        if engineSinks.isEmpty {
            cancelInboxChanges()
        }
        // The Dart side keeps a permanent auth-event listener, so this fires at
        // engine teardown. Give parity with Android's onDetachedFromEngine:
        // unregister the auth-token provider and fail any in-flight requests
        // immediately rather than leaving them suspended until the SDK timeout.
        unregisterAuthTokenProvider(reason: "Flutter engine detached")
    }

    private func replayCachedEvents(to events: FlutterEventSink) {
        // If we have cached values from early app launch, send them now.
        // This solves the race condition where values arrive before Flutter is ready.
        if let cachedToken = cachedToken {
            events(cachedToken)
            self.cachedToken = nil
        }
        if let cachedError = cachedError {
            events(cachedError)
            self.cachedError = nil
        }
        replayCachedPushEvents(to: events)
    }

    fileprivate func releaseCachedPushEvents() {
        guard let eventSink else { return }
        replayCachedPushEvents(to: eventSink)
    }

    fileprivate func removeRegisteredEngine(_ engine: EngineEventStream) {
        registeredEngines.remove(engine)
        #if canImport(KlaviyoForms)
        DispatchQueue.main.async { self.clearDisplayGate(for: engine) }
        #endif
        if backgroundChannel === engine.backgroundChannel {
            backgroundChannel = nil
            isBackgroundHandlerRegistered = false
        }
        releaseCachedPushEvents()
    }

    private func replayCachedPushEvents(to events: FlutterEventSink) {
        guard !waitingForUI else { return }
        if let cachedOpenedNotification = cachedOpenedNotification {
            events(cachedOpenedNotification)
            self.cachedOpenedNotification = nil
        }
        if let cachedSilentPush = cachedSilentPush {
            events(cachedSilentPush)
            self.cachedSilentPush = nil
        }
        if let cachedPushAction {
            events(cachedPushAction)
            self.cachedPushAction = nil
        }
    }
}

private func formsListenerEpoch(_ arguments: Any?) -> String? {
    (arguments as? [String: Any])?["listenerEpoch"] as? String
}

/// A listening engine's event sink.
private struct EngineSink {
    let owner: ObjectIdentifier
    let sink: FlutterEventSink
    var listenerEpoch: String?
    let hasViewController: () -> Bool
}

/// Per-engine `klaviyo_events` stream handler that registers the engine's sink
/// with the shared plugin.
private final class EngineEventStream: NSObject, FlutterStreamHandler {
    let backgroundChannel: FlutterMethodChannel
    let methodChannel: FlutterMethodChannel
    private weak var registrar: FlutterPluginRegistrar?
    private var hasListened = false

    var waitingForUI: Bool {
        !hasListened && registrar?.viewController != nil
    }

    init(registrar: FlutterPluginRegistrar) {
        self.registrar = registrar
        methodChannel = FlutterMethodChannel(name: "klaviyo_sdk", binaryMessenger: registrar.messenger())
        backgroundChannel = FlutterMethodChannel(
            name: "klaviyo_sdk_background",
            binaryMessenger: registrar.messenger()
        )
    }

    func onListen(
        withArguments arguments: Any?,
        eventSink events: @escaping FlutterEventSink
    ) -> FlutterError? {
        hasListened = true
        KlaviyoFlutterSdkPlugin.shared.addListener(
            EngineSink(
                owner: ObjectIdentifier(self),
                sink: events,
                listenerEpoch: formsListenerEpoch(arguments)
            ) { [weak self] in
                self?.registrar?.viewController != nil
            }
        )
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        KlaviyoFlutterSdkPlugin.shared.removeListener(ObjectIdentifier(self))
        KlaviyoFlutterSdkPlugin.shared.releaseCachedPushEvents()
        return nil
    }

    /// Called by the Flutter engine on deallocation for published values.
    @objc(detachFromEngineForRegistrar:)
    func detachFromEngine(for registrar: FlutterPluginRegistrar) {
        KlaviyoFlutterSdkPlugin.shared.removeListener(ObjectIdentifier(self))
        KlaviyoFlutterSdkPlugin.shared.removeRegisteredEngine(self)
    }
}

// MARK: - AppDelegate Lifecycle & Notification Forwarding

extension KlaviyoFlutterSdkPlugin {
    /// Automatic Token Interception
    /// This is called automatically by Flutter because we used `registrar.addApplicationDelegate`.
    @objc
    public func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let tokenString = deviceToken.map { String(format: "%02x", $0) }.joined()
        Logger.klaviyoFlutterSDK.info("APNs token received")

        // Respect `klaviyo_automatic_push_token_forwarding` in Info.plist when explicitly set:
        // unset -> no other path is active, this plugin forwards (today's default, unchanged).
        // true -> the native SDK's own app-delegate swizzler already installed itself via its
        //   pre-main `+load` hook and forwards the token itself; skip to avoid a duplicate call.
        // false -> explicit opt-out; forward nothing automatically.
        let forwardingKey = "klaviyo_automatic_push_token_forwarding"
        let automaticForwardingFlag = Bundle.main.infoDictionary?[forwardingKey] as? Bool
        if automaticForwardingFlag == nil {
            KlaviyoSDK().set(pushToken: deviceToken)
        }

        // Create event payload
        let eventData: [String: Any] = [
            "type": "push_token_received",
            "data": ["token": tokenString]
        ]

        // Send to Flutter (or cache if Flutter is not ready)
        if let eventSink {
            eventSink(eventData)
        } else {
            Logger.klaviyoFlutterSDK.notice("Flutter not ready. Caching push token event.")
            cachedToken = eventData
        }
    }

    @objc
    public func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        let description = error.localizedDescription
        Logger.klaviyoFlutterSDK.warning(
            "Failed to register for remote notifications: \(description, privacy: .public)"
        )

        // Create error payload
        let errorData: [String: Any] = [
            "type": "push_token_error",
            "data": ["error": error.localizedDescription]
        ]

        // Send to Flutter (or cache if Flutter is not ready)
        if let eventSink {
            eventSink(errorData)
        } else {
            Logger.klaviyoFlutterSDK.notice("Flutter not ready. Caching push token error event.")
            cachedError = errorData
        }
    }

    public func handleNotificationResponse(_ response: UNNotificationResponse) {
        let userInfo = response.notification.request.content.userInfo
        defer {
            _ = KlaviyoSDK().handle(notificationResponse: response, withCompletionHandler: {})
        }
        if response.actionIdentifier == UNNotificationDismissActionIdentifier {
            Logger.klaviyoFlutterSDK.info("Push notification dismissed")
            cachedOpenedNotification = nil
            cachedPushAction = nil
            return
        }
        Logger.klaviyoFlutterSDK.info("Push notification opened")

        // Each notification interaction supersedes any push action still cached
        // for a not-yet-ready Flutter listener, including when this interaction
        // produces no push-action payload (e.g. a deep-link body tap).
        cachedPushAction = nil
        let pushAction = pushActionPayload(for: response, userInfo: userInfo)

        // 1. Prepare Payload, with the tapped button or web URL under `action`
        var eventPayload: [String: Any] = [
            "type": "push_notification_opened",
            "data": userInfo
        ]
        if let pushAction {
            eventPayload["action"] = pushAction
        }

        if !hasBecomeActive, !launchResponseRecorded {
            initialPushNotification = eventPayload
            launchResponseRecorded = true
        }

        // 2. Send to Flutter (or Cache if Flutter is asleep)
        if let eventSink = eventSink, !waitingForUI {
            eventSink(eventPayload)
        } else {
            Logger.klaviyoFlutterSDK.notice("Flutter not ready. Caching notification open event.")
            cachedOpenedNotification = eventPayload
        }

        // 3. Surface the open_url action / action-button tap as a typed push action
        // event, in parallel with the raw opened-notification event above.
        if let pushAction {
            forwardPushAction(pushAction)
        }
    }

    /// Builds the push-action event for an `open_url` body tap or an
    /// action-button tap, or nil for any other interaction. The native SDK still
    /// performs the actual dispatch (opening the URL / launching the app); this
    /// only describes the tap so Flutter apps can react.
    ///
    /// Scheme handling is deliberately left to the native SDK: whatever URL the
    /// payload carries is forwarded verbatim, including special schemes such as
    /// `mailto:`/`tel:`/`sms:`. The plugin does not re-implement the SDK's
    /// scheme allowlist.
    private func pushActionPayload(
        for response: UNNotificationResponse,
        userInfo: [AnyHashable: Any]
    ) -> [String: Any]? {
        let actionIdentifier = response.actionIdentifier

        var eventPayload: [String: Any]?

        if actionIdentifier == UNNotificationDefaultActionIdentifier {
            // Body tap. A deep-link `url` takes precedence over `web_url` in the
            // native SDK, but only when it parses as a URL (mirrors
            // `klaviyoDeepLinkURL`); otherwise the SDK dispatches `web_url`.
            let deepLinkUrl = (userInfo["url"] as? String).flatMap(URL.init(string:))
            if deepLinkUrl == nil,
               let webUrl = userInfo["web_url"] as? String, !webUrl.isEmpty {
                eventPayload = [
                    "type": "push_open_web_url",
                    "data": ["url": webUrl]
                ]
            }
        } else if actionIdentifier != UNNotificationDismissActionIdentifier {
            // Action-button tap: the identifier is the tapped button's id. Look
            // it up in body.action_buttons to recover its label/action/url.
            guard let body = userInfo["body"] as? [String: Any],
                  let buttons = body["action_buttons"] as? [[String: Any]],
                  let button = buttons.first(where: {
                      $0["id"] as? String == actionIdentifier
                  }) else {
                Logger.klaviyoFlutterSDK.warning(
                    "No action button matches identifier '\(actionIdentifier)'; dropping tap."
                )
                return nil
            }
            // Dart's KlaviyoPushAction.fromMap requires `action`, so drop
            // incomplete taps here with a log rather than silently downstream.
            guard let action = button["action"] as? String else {
                Logger.klaviyoFlutterSDK.warning(
                    "Action button '\(actionIdentifier)' has no action type; dropping tap."
                )
                return nil
            }
            var data: [String: Any] = ["id": actionIdentifier, "action": action]
            if let label = button["label"] as? String {
                data["label"] = label
            }
            if let buttonUrl = button["url"] as? String {
                data["url"] = buttonUrl
            }
            eventPayload = [
                "type": "push_action_button_tapped",
                "data": data
            ]
        }

        return eventPayload
    }

    /// Sends a push-action event to Flutter, or caches it until Flutter listens.
    private func forwardPushAction(_ eventPayload: [String: Any]) {
        if let eventSink, !waitingForUI {
            eventSink(eventPayload)
        } else {
            Logger.klaviyoFlutterSDK.notice("Flutter not ready. Caching push action event.")
            cachedPushAction = eventPayload
        }
    }

    /// Routes Klaviyo push data by app state, like `handleSilentPush(userInfo:fetchCompletionHandler:)`,
    /// but cannot delay the system completion handler, so iOS may suspend the app before the
    /// Dart background handler finishes.
    @available(*, deprecated, message: "Use handleSilentPush(userInfo:fetchCompletionHandler:)")
    public func handleSilentPush(userInfo: [AnyHashable: Any]) {
        handleSilentPush(userInfo: userInfo, fetchCompletionHandler: { _ in })
    }

    func emitPushDataToStream(userInfo: [AnyHashable: Any]) {
        Logger.klaviyoFlutterSDK.info("Push data received")

        // Prepare payload
        let eventPayload: [String: Any] = [
            "type": "silent_push_received",
            "data": userInfo
        ]

        // Send to Flutter (or cache if Flutter is not ready)
        if let eventSink = eventSink, !waitingForUI {
            eventSink(eventPayload)
        } else {
            Logger.klaviyoFlutterSDK.notice("Flutter not ready. Caching push data event.")
            cachedSilentPush = eventPayload
        }
    }
}

// MARK: - Logging Toggle

extension KlaviyoFlutterSdkPlugin {
    func handleSetLoggingEnabled(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
              let enabled = args["enabled"] as? Bool
        else {
            result(FlutterError(
                code: "INVALID_ARGUMENTS",
                message: "Invalid arguments for setLoggingEnabled",
                details: nil
            ))
            return
        }
        KlaviyoSDK().setLoggingEnabled(enabled)
        result(nil)
    }
}

// MARK: - Auth Token Bridging

extension KlaviyoFlutterSdkPlugin {
    /// Pending auth token requests keyed by correlation ID. The native SDK's
    /// async provider closure suspends on a continuation stored here until the
    /// Dart side responds (or the request is cancelled by the SDK's timeout).
    ///
    /// A `CheckedContinuation` must be resumed exactly once. All access is
    /// serialized through `authTokenLock`, and every resume path first removes
    /// the entry — whichever path removes it wins and resumes; any later path
    /// finds nothing and is a no-op. Stored statically (like the shared
    /// instance) so the `@Sendable` provider closure never captures `self`.
    private static var pendingAuthTokenRequests: [String: PendingAuthTokenRequest] = [:]
    private static let authTokenLock = NSLock()

    /// Monotonic registration generation, bumped on every register and
    /// unregister (guarded by `authTokenLock`). A pending request carries the
    /// generation captured when its provider was registered; if that no longer
    /// matches the current generation at response time, the provider was torn
    /// down or replaced while the request was in flight, so it is failed rather
    /// than answered with a different registration's token. The lock (per-op
    /// atomicity) does not by itself prevent a store-after-drain during
    /// re-registration, and the SDK's unregister cancellation is asynchronous —
    /// so the generation is what deterministically closes that race.
    private static var authTokenGeneration = 0

    fileprivate struct PendingAuthTokenRequest {
        let continuation: CheckedContinuation<String, Error>
        let generation: Int
    }

    /// Bumps and returns the next generation under the lock.
    fileprivate static func nextAuthTokenGeneration() -> Int {
        authTokenLock.lock()
        defer { authTokenLock.unlock() }
        authTokenGeneration += 1
        return authTokenGeneration
    }

    /// Reads the current generation under the lock.
    fileprivate static func currentAuthTokenGeneration() -> Int {
        authTokenLock.lock()
        defer { authTokenLock.unlock() }
        return authTokenGeneration
    }

    /// Registers a wrapper-owned provider with the native SDK. When the SDK
    /// invokes it, generates a correlation id, suspends on a continuation, and
    /// emits an `auth_token_requested` event to Dart; the SDK's timeout cancels
    /// the task, which evicts and fails the continuation.
    private func registerAuthTokenProvider() {
        // Capture this registration's generation now; the closure holds it by
        // value, so a request stored by an in-flight callback that races a
        // teardown is recognized as stale at response time.
        let generation = KlaviyoFlutterSdkPlugin.nextAuthTokenGeneration()
        KlaviyoSDK().registerAuthTokenProvider { () async throws -> String in
            let id = UUID().uuidString
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    KlaviyoFlutterSdkPlugin.storeAuthTokenContinuation(
                        continuation,
                        for: id,
                        generation: generation
                    )
                    // Close the cancellation-before-store race: if the task was
                    // already cancelled, `onCancel` ran before the continuation
                    // existed and its removal was a no-op. Re-check here (after
                    // storing) and resume immediately so the request can't hang
                    // until the SDK timeout. The lock-guarded remove keeps this
                    // exactly-once vs. onCancel / a response.
                    if Task.isCancelled {
                        KlaviyoFlutterSdkPlugin.removeAuthTokenContinuation(for: id)?
                            .continuation.resume(throwing: CancellationError())
                        return
                    }
                    // Emit on the shared instance so the closure never captures
                    // `self`. If the event sink is unavailable the emit path
                    // fails and evicts the continuation.
                    KlaviyoFlutterSdkPlugin.shared.emitAuthTokenRequest(id: id)
                }
            } onCancel: {
                KlaviyoFlutterSdkPlugin.removeAuthTokenContinuation(for: id)?
                    .continuation.resume(throwing: CancellationError())
            }
        }
    }

    /// Detaches the provider from the native SDK and, for defense-in-depth +
    /// parity with Android, proactively fails any pending requests with
    /// [reason]. The lock-guarded remove keeps resolution exactly-once.
    private func unregisterAuthTokenProvider(
        reason: String = "Auth token provider was unregistered"
    ) {
        KlaviyoSDK().unregisterAuthTokenProvider()
        // Bump the generation so any request stored by an in-flight callback
        // that races this teardown is treated as stale at response time, then
        // fail and evict the requests present now.
        _ = KlaviyoFlutterSdkPlugin.nextAuthTokenGeneration()
        KlaviyoFlutterSdkPlugin.failAllPendingAuthTokenRequests(reason: reason)
    }

    /// Parses a `respondToAuthTokenRequest` method call and resolves the
    /// corresponding pending request.
    private func handleRespondToAuthTokenRequest(
        call: FlutterMethodCall,
        result: @escaping FlutterResult
    ) {
        guard let args = call.arguments as? [String: Any],
              let id = args["id"] as? String
        else {
            result(FlutterError(
                code: "INVALID_ARGUMENTS",
                message: "Invalid auth token response",
                details: nil
            ))
            return
        }
        respondToAuthTokenRequest(
            id: id,
            token: args["jwt"] as? String,
            error: args["error"] as? String,
            isConnectivityError: args["isConnectivityError"] as? Bool ?? false
        )
        result(nil)
    }

    /// Stores a pending request (continuation + its registration generation)
    /// under the lock.
    fileprivate static func storeAuthTokenContinuation(
        _ continuation: CheckedContinuation<String, Error>,
        for id: String,
        generation: Int
    ) {
        authTokenLock.lock()
        pendingAuthTokenRequests[id] = PendingAuthTokenRequest(
            continuation: continuation,
            generation: generation
        )
        authTokenLock.unlock()
    }

    /// Claims and removes a pending request under the lock. Whichever path
    /// removes it first wins; later paths get `nil` and are no-ops.
    fileprivate static func removeAuthTokenContinuation(
        for id: String
    ) -> PendingAuthTokenRequest? {
        authTokenLock.lock()
        defer { authTokenLock.unlock() }
        return pendingAuthTokenRequests.removeValue(forKey: id)
    }

    /// Fails and evicts every pending request (used on unregister).
    fileprivate static func failAllPendingAuthTokenRequests(reason: String) {
        authTokenLock.lock()
        let pending = pendingAuthTokenRequests
        pendingAuthTokenRequests.removeAll()
        authTokenLock.unlock()
        for (_, request) in pending {
            request.continuation.resume(throwing: authTokenError(reason))
        }
    }

    fileprivate static func authTokenError(_ message: String) -> NSError {
        NSError(
            domain: "KlaviyoFlutterSdk",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }

    /// Emits an `auth_token_requested` event to Dart on the main thread. If the
    /// event sink is unavailable (Flutter not listening), the pending request
    /// is failed and evicted immediately rather than hung until the SDK timeout.
    /// The payload carries only the correlation id — never a token.
    private func emitAuthTokenRequest(id: String) {
        DispatchQueue.main.async {
            guard let eventSink = self.eventSink else {
                KlaviyoFlutterSdkPlugin.removeAuthTokenContinuation(for: id)?
                    .continuation.resume(throwing: KlaviyoFlutterSdkPlugin.authTokenError(
                        "Unable to reach the Dart auth token provider (event sink unavailable)"
                    ))
                return
            }
            eventSink([
                "type": "auth_token_requested",
                "data": ["id": id]
            ])
        }
    }

    /// Resolves a pending auth token request. Called from the method channel
    /// once the Dart provider has produced a token (`jwt`) or failed (`error`).
    /// Unknown or already-resolved IDs are ignored. When `isConnectivityError`
    /// is `true`, the failure is surfaced as a `URLError` with a connectivity
    /// code so the SDK's connectivity-driven refresh retry recognizes it.
    private func respondToAuthTokenRequest(
        id: String,
        token: String?,
        error: String?,
        isConnectivityError: Bool
    ) {
        guard let pending = KlaviyoFlutterSdkPlugin.removeAuthTokenContinuation(for: id) else {
            return
        }
        if pending.generation != KlaviyoFlutterSdkPlugin.currentAuthTokenGeneration() {
            // The provider was unregistered/replaced while this request was in
            // flight, so it belongs to a superseded registration. Fail it rather
            // than answer it with a different registration's token.
            pending.continuation.resume(
                throwing: KlaviyoFlutterSdkPlugin.authTokenError(
                    "Auth token request superseded by re-registration"
                )
            )
            return
        }
        let continuation = pending.continuation
        if let token {
            continuation.resume(returning: token)
        } else {
            let message = error ?? "Auth token provider returned no token"
            if isConnectivityError {
                continuation.resume(throwing: URLError(
                    .notConnectedToInternet,
                    userInfo: [NSLocalizedDescriptionKey: message]
                ))
            } else {
                continuation.resume(throwing: KlaviyoFlutterSdkPlugin.authTokenError(message))
            }
        }
    }
}

// MARK: - Mobile Inbox

#if canImport(KlaviyoInbox)
extension KlaviyoFlutterSdkPlugin {
    /// Maps the Dart wire value onto the native read filter.
    static func inboxReadFilter(from wireValue: String?) -> InboxReadFilter? {
        switch wireValue {
        // An absent value keeps the native default rather than being an error.
        case nil, "all": return .all
        case "unread": return .unread
        case "read": return .read
        default: return nil
        }
    }

    /// Maps the Dart wire value onto the native archive filter.
    static func inboxArchiveFilter(from wireValue: String?) -> InboxArchiveFilter? {
        switch wireValue {
        // An absent value keeps the native default rather than being an error.
        case nil, "active": return .active
        case "archived": return .archived
        case "all": return .all
        default: return nil
        }
    }

    /// A `types` argument that is not a list of known type names.
    struct InvalidInboxTypes: Error {
        let message: String
    }

    /// Maps the Dart wire `types` value onto the native set.
    ///
    /// An absent or null value is `nil`, meaning every type. An empty list is an
    /// empty set, which matches nothing. A value that is not a list of known
    /// type names fails.
    static func inboxTypes(from wireValue: Any?) -> Result<Set<InboxMessageType>?, InvalidInboxTypes> {
        if wireValue == nil || wireValue is NSNull {
            return .success(nil)
        }
        guard let names = wireValue as? [Any] else {
            return .failure(InvalidInboxTypes(message: "Inbox types must be a list of strings"))
        }
        var types: Set<InboxMessageType> = []
        for name in names {
            switch name as? String {
            case "push": types.insert(.push)
            case "unknown": types.insert(.unknown)
            default:
                return .failure(InvalidInboxTypes(message: "Unknown inbox message type: \(name)"))
            }
        }
        return .success(types)
    }

    /// The error for a `types` argument that `inboxTypes(from:)` rejected.
    static func invalidInboxTypesError(_ wireValue: Any?) -> FlutterError {
        var message = "Inbox types must be a list of strings"
        if case let .failure(failure) = inboxTypes(from: wireValue) {
            message = failure.message
        }
        return FlutterError(code: "INVALID_ARGUMENTS", message: message, details: nil)
    }

    /// Maps the Dart wire value onto the native state change.
    static func inboxMessageStateChange(from wireValue: String) -> InboxMessageStateChange? {
        switch wireValue {
        case "read": return .read
        case "unread": return .unread
        case "archived": return .archived
        case "unarchived": return .unarchived
        default: return nil
        }
    }

    /// Maps a native inbox failure onto the Dart-facing error code.
    static func inboxError(_ error: Error) -> FlutterError {
        switch error {
        case InboxError.invalidCursor:
            return FlutterError(
                code: "INBOX_INVALID_CURSOR",
                message: "The inbox cursor is not from this inbox",
                details: nil
            )
        default:
            return FlutterError(
                code: "INBOX_STORAGE_FAILURE",
                message: "The inbox store could not complete the call",
                details: nil
            )
        }
    }

    /// Serializes a page into the normalized bridge shape.
    ///
    /// Only the fields the Dart model declares are emitted — never a raw APNs
    /// payload or a persistence type.
    static func bridgeMap(for page: InboxPage) -> [String: Any?] {
        [
            "messages": page.messages.map { bridgeMap(for: $0) },
            // The cursor is opaque: forward the native token verbatim.
            "nextCursor": page.nextCursor?.token
        ]
    }

    static func bridgeMap(for message: InboxMessage) -> [String: Any?] {
        [
            "id": message.id,
            "title": message.title,
            "body": message.body,
            "thumbnailUrl": message.thumbnailURL?.absoluteString,
            "defaultDestination": bridgeMap(for: message.defaultDestination),
            "sentAt": epochMillis(message.sentAt),
            "delivery": message.delivery.rawValue,
            "state": [
                "isRead": message.state.isRead,
                "isArchived": message.state.isArchived
            ],
            "attribution": message.attribution,
            "content": bridgeMap(for: message.content)
        ]
    }

    /// Serializes a message's typed content. The switch has no default, so a content type added to the
    /// native SDK fails to compile here until it is mapped.
    static func bridgeMap(for content: InboxContent) -> [String: Any?] {
        switch content {
        case let .push(push):
            return [
                "type": "push",
                "title": push.title,
                "body": push.body,
                "media": push.media.map { media in
                    ["url": media.url.absoluteString, "type": media.type] as [String: Any?]
                },
                "actions": push.actions.map { action in
                    [
                        "id": action.id,
                        "label": action.label,
                        "destination": bridgeMap(for: action.destination)
                    ] as [String: Any?]
                },
                "customData": push.customData,
                "badge": push.badge.map { badge in
                    [
                        "apsBadge": badge.apsBadge,
                        "config": badge.config,
                        "value": badge.value,
                        "notificationCount": badge.notificationCount
                    ] as [String: Any?]
                },
                "receivedAt": epochMillis(push.receivedAt)
            ]
        case let .unknown(type, json):
            return [
                "type": "unknown",
                "rawType": type,
                // The JSON is kept as sent; it is text, so it crosses the bridge as a string.
                "json": String(bytes: json, encoding: .utf8) ?? ""
            ]
        }
    }

    static func bridgeMap(for destination: InboxDestination) -> [String: Any?] {
        ["type": destination.type.rawValue, "url": destination.url?.absoluteString]
    }

    /// Converts an optional date to epoch milliseconds, or nil.
    static func epochMillis(_ date: Date?) -> Int? {
        date.map { Int(($0.timeIntervalSince1970 * 1000).rounded()) }
    }

    /// Starts forwarding native inbox changes to Dart as payload-free
    /// `inbox_changed` events, replacing any existing subscription.
    ///
    /// The native `changes` stream fires for a captured push, a message state
    /// change, or a clear — in this process or the Notification Service
    /// Extension. It carries no data, so Dart re-fetches whatever it shows.
    func subscribeToInboxChanges() {
        cancelInboxChanges()
        inboxChangeTask = Task { @MainActor [weak self] in
            for await _ in KlaviyoSDK().mobileInbox.changes {
                guard let self else { return }
                self.eventSink?(["type": "inbox_changed"])
            }
        }
    }

    /// Stops forwarding inbox changes.
    func cancelInboxChanges() {
        inboxChangeTask?.cancel()
        inboxChangeTask = nil
    }
}

#else
extension KlaviyoFlutterSdkPlugin {
    /// No-op: without the inbox module there is no change signal to forward.
    func subscribeToInboxChanges() {}

    func cancelInboxChanges() {}
}
#endif

// MARK: - Helpers

extension KlaviyoFlutterSdkPlugin {
    /// The single "inbox module absent from this build" error, used by both the
    /// inbox-enabled and inbox-disabled paths so the Dart-facing code and
    /// message cannot drift apart.
    static func inboxUnavailableError() -> FlutterError {
        FlutterError(
            code: "INBOX_UNAVAILABLE",
            message: "Mobile Inbox isn't in this build. Did you mean to include it? " +
                "Set KLAVIYO_INCLUDE_INBOX=true in your Podfile (CocoaPods) " +
                "or in the build environment (Swift Package Manager), " +
                "then run flutter clean and rebuild.",
            details: nil
        )
    }

    enum SubscriptionParsingError: Error {
        case unknownConsentType(String)
    }

    func handleCreateSubscription(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
              let subscriptionData = args["subscription"] as? [String: Any],
              let listId = subscriptionData["listId"] as? String,
              // Trimmed to match Android's isNullOrBlank(), so a whitespace-only listId is
              // rejected on both platforms rather than reaching one native SDK and not the other.
              !listId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            result(
                FlutterError(
                    code: "SUBSCRIPTION_ERROR",
                    message: "Subscription listId cannot be null or empty",
                    details: nil
                )
            )
            return
        }

        let customSource = subscriptionData["customSource"] as? String
        let subscription: Subscription

        if let channelsData = subscriptionData["channels"] as? [String: Any] {
            do {
                subscription = try Subscription(
                    listId: listId,
                    channels: parseSubscriptionChannels(from: channelsData),
                    customSource: customSource
                )
            } catch {
                result(
                    FlutterError(
                        code: "SUBSCRIPTION_ERROR",
                        message: "Invalid subscription consent type",
                        details: "\(error)"
                    )
                )
                return
            }
        } else {
            // An absent channels key means "all available marketing" - the broad grant is only
            // reachable through the named factory on both this SDK and Dart.
            subscription = Subscription.allAvailableMarketing(listId: listId, customSource: customSource)
        }

        KlaviyoSDK().create(subscription: subscription)
        result(nil)
    }

    /// Maps the Dart channels payload onto `Subscription.Channels`. An absent channel stays nil
    /// (leave it untouched); an empty array becomes an empty option set, so the iOS SDK's own
    /// validation reports it rather than this bridge silently dropping the channel.
    private func parseSubscriptionChannels(
        from channelsData: [String: Any]
    ) throws -> Subscription.Channels {
        try Subscription.Channels(
            email: (channelsData["email"] as? [Any]).map { try parseEmailConsent($0) },
            sms: (channelsData["sms"] as? [Any]).map { try parseMessagingConsent($0) },
            whatsapp: (channelsData["whatsapp"] as? [Any]).map { try parseMessagingConsent($0) }
        )
    }

    /// Consent types are mapped explicitly rather than by raw value so the wire format stays
    /// decoupled from the native option-set bit positions. These are OptionSets, not enums, so
    /// sub-types are folded together rather than collected into a set.
    private func parseEmailConsent(_ rawConsents: [Any]) throws -> Subscription.Channels.Email {
        try rawConsents.reduce(into: Subscription.Channels.Email()) { consent, value in
            switch value as? String {
            case "marketing": consent.insert(.marketing)
            case "open_tracking": consent.insert(.openTracking)
            default:
                throw SubscriptionParsingError.unknownConsentType(String(describing: value))
            }
        }
    }

    private func parseMessagingConsent(_ rawConsents: [Any]) throws -> Subscription.Channels.Messaging {
        try rawConsents.reduce(into: Subscription.Channels.Messaging()) { consent, value in
            switch value as? String {
            case "marketing": consent.insert(.marketing)
            case "transactional": consent.insert(.transactional)
            default:
                throw SubscriptionParsingError.unknownConsentType(String(describing: value))
            }
        }
    }

    private func parseLocation(from profileData: [String: Any]) -> Profile.Location? {
        guard let locationData = profileData["location"] as? [String: Any] else { return nil }
        return Profile.Location(
            address1: locationData["address1"] as? String,
            address2: locationData["address2"] as? String,
            city: locationData["city"] as? String,
            country: locationData["country"] as? String,
            latitude: locationData["latitude"] as? Double,
            longitude: locationData["longitude"] as? Double,
            region: locationData["region"] as? String,
            zip: locationData["zip"] as? String,
            timezone: locationData["timezone"] as? String
        )
    }
}

// MARK: - Form Lifecycle Events

@MainActor
extension KlaviyoFlutterSdkPlugin {
    #if canImport(KlaviyoForms)
    private func registerDisplayGate(for engine: EngineEventStream) {
        KlaviyoSDK().registerFormDisplayBridgeHandler { [weak engine] form, reply in
            guard let engine else {
                reply.resolve(true)
                return
            }
            engine.methodChannel.invokeMethod("formWillDisplay", arguments: [
                "formId": form.formId,
                "formName": form.formName,
                "formType": form.formType
            ]) { result in
                reply.resolve((result as? Bool) != false)
            }
        }
        displayGateOwner = engine
    }

    private func clearDisplayGate(for engine: EngineEventStream) {
        guard displayGateOwner === engine else { return }
        KlaviyoSDK().unregisterFormWillDisplayHandler()
        displayGateOwner = nil
    }
    #endif

    /// Subscribe to form lifecycle events from the iOS SDK
    func subscribeToFormLifecycleEvents() {
        #if canImport(KlaviyoForms)
        // Unregister any existing handler to prevent duplicates
        KlaviyoSDK().unregisterFormLifecycleHandler()

        KlaviyoSDK().registerFormLifecycleHandler { [weak self] event in
            guard let self = self else { return }

            var data: [String: Any] = [
                "formId": event.formId,
                "formName": event.formName
            ]

            switch event {
            case .formShown:
                data["event"] = "formShown"
            case .formDismissed:
                data["event"] = "formDismissed"
            case let .formCtaClicked(_, _, buttonLabel, deepLinkUrl):
                data["event"] = "formCtaClicked"
                data["buttonLabel"] = buttonLabel
                data["deepLinkUrl"] = deepLinkUrl.absoluteString
            }

            let eventPayload: [String: Any] = [
                "type": "form_lifecycle_event",
                "data": data
            ]

            DispatchQueue.main.async {
                self.eventSink?(eventPayload)
            }
        }
        #else
        Logger.klaviyoFlutterSDK.warning("Form lifecycle events not available: forms module not included")
        #endif
    }
}

extension Data {
    init?(hexString: String) {
        let cleanString = hexString.replacingOccurrences(of: " ", with: "")
        let length = cleanString.count
        guard length % 2 == 0 else { return nil }

        var data = Data(capacity: length / 2)
        var index = cleanString.startIndex

        for _ in 0..<(length / 2) {
            let nextIndex = cleanString.index(index, offsetBy: 2)
            let byteString = cleanString[index..<nextIndex]
            guard let byte = UInt8(byteString, radix: 16) else { return nil }
            data.append(byte)
            index = nextIndex
        }

        self = data
    }
}
