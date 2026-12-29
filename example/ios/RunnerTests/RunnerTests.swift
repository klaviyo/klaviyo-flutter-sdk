@testable import klaviyo_flutter_sdk
import Flutter
import UIKit
import XCTest

class RunnerTests: XCTestCase {
    func testModuleCheckReportsInfoPlistMismatches() {
        func missingFlags(_ value: Any?, linked: Bool) -> [Bool] {
            let module = ModuleCheck.Module(setting: "KEY", name: "Name", feature: "None", isLinked: linked)
            return ModuleCheck.mismatches(infoPlist: value.map { ["KEY": $0] } ?? [:], modules: [module])
                .map(\.isMissing)
        }
        XCTAssertEqual(missingFlags(true, linked: false), [true])
        XCTAssertEqual(missingFlags("true", linked: false), [true])
        XCTAssertEqual(missingFlags(false, linked: true), [false])
        XCTAssertEqual(missingFlags("false", linked: true), [false])
        XCTAssertEqual(missingFlags(true, linked: true), [])
        XCTAssertEqual(missingFlags(false, linked: false), [])
        for linked in [true, false] {
            XCTAssertEqual(missingFlags(nil, linked: linked), [])
            XCTAssertEqual(missingFlags("YES", linked: linked), [])
        }
    }

    func testUnavailableErrorNamesTheModuleAndSwitch() {
        let forms = ModuleCheck.unavailableError(.forms)
        XCTAssertEqual(forms.code, "FORMS_NOT_AVAILABLE")
        XCTAssertTrue(forms.message?.contains("KlaviyoForms") == true)
        XCTAssertTrue(forms.message?.contains("KLAVIYO_INCLUDE_FORMS") == true)

        let geofencing = ModuleCheck.unavailableError(.geofencing)
        XCTAssertEqual(geofencing.code, "GEOFENCING_NOT_AVAILABLE")
        XCTAssertTrue(geofencing.message?.contains("KlaviyoLocation") == true)
        XCTAssertTrue(geofencing.message?.contains("KLAVIYO_INCLUDE_LOCATION") == true)

        let inbox = ModuleCheck.unavailableError(.inbox)
        XCTAssertEqual(inbox.code, "INBOX_UNAVAILABLE")
        XCTAssertTrue(inbox.message?.contains("KlaviyoInbox") == true)
        XCTAssertTrue(inbox.message?.contains("KLAVIYO_INCLUDE_INBOX") == true)
    }

    func testPushDataRequiresKlaviyoMarker() {
        let cases: [([AnyHashable: Any], Bool)] = [
            (["_k": ["c": "silent"], "aps": ["content-available": 1]], true),
            (["_k": ["c": "visible"], "aps": ["alert": "Hello"], "key_value_pairs": ["a": "b"]], true),
            (["body": ["_k": ["c": "nested"]], "aps": ["content-available": 1]], true),
            (["aps": ["content-available": 1]], false),
            (["aps": ["alert": "Hello"], "key_value_pairs": ["a": "b"]], false),
            (["_k": ["c": "visible"], "aps": ["alert": "Hello"]], false)
        ]
        for (payload, expected) in cases {
            XCTAssertEqual(KlaviyoFlutterSdkPlugin.isPushData(payload), expected, "Payload: \(payload)")
        }
    }

    func testWillPresentPushDataRequiresKlaviyoMarkerAndKeyValuePairs() {
        let cases: [([AnyHashable: Any], Bool)] = [
            (["_k": ["c": "silent"], "aps": ["content-available": 1]], false),
            (["_k": ["c": "visible"], "aps": ["alert": "Hello"], "key_value_pairs": ["a": "b"]], true),
            ([
                "body": ["_k": ["c": "nested"]],
                "aps": ["alert": "Hello"],
                "key_value_pairs": ["a": "b"]
            ], true),
            (["aps": ["content-available": 1]], false),
            (["aps": ["alert": "Hello"], "key_value_pairs": ["a": "b"]], false),
            (["_k": ["c": "visible"], "aps": ["alert": "Hello"]], false)
        ]
        for (payload, expected) in cases {
            XCTAssertEqual(
                KlaviyoFlutterSdkPlugin.isWillPresentPushData(payload), expected, "Payload: \(payload)"
            )
        }
    }

    func testPushDataDedupeUsesTheSameMarkerLocations() {
        let topLevel: [AnyHashable: Any] = ["_k": ["c": "campaign"]]
        let nested: [AnyHashable: Any] = ["body": ["_k": ["c": "campaign"]]]
        let both: [AnyHashable: Any] = ["_k": ["c": "campaign"], "body": ["_k": ["c": "other"]]]
        let expected = KlaviyoFlutterSdkPlugin.pushDataDedupeKey(userInfo: topLevel, requestIdentifier: nil)
        XCTAssertNotNil(expected)
        XCTAssertEqual(
            KlaviyoFlutterSdkPlugin.pushDataDedupeKey(userInfo: nested, requestIdentifier: nil), expected
        )
        XCTAssertEqual(
            KlaviyoFlutterSdkPlugin.pushDataDedupeKey(userInfo: both, requestIdentifier: nil), expected
        )
    }

    private let klaviyoUserInfo: [AnyHashable: Any] = ["body": ["_k": ["c": "campaign"]], "url": "app://deal"]
    private let otherUserInfo: [AnyHashable: Any] = ["aps": ["alert": "Hello"], "provider": "other"]

    private func assertPayload(
        _ actual: [String: Any]?, _ expected: [String: Any], line: UInt = #line
    ) {
        XCTAssertEqual(actual as NSDictionary?, expected as NSDictionary, line: line)
    }

    private func openedPayload(_ userInfo: [AnyHashable: Any]) -> [String: Any] {
        ["type": "push_notification_opened", "data": userInfo]
    }

    func testKlaviyoTapAtLaunchIsCachedAndRecordedAsLaunchTap() {
        let plugin = KlaviyoFlutterSdkPlugin()
        plugin.handleNotificationResponse(
            userInfo: klaviyoUserInfo, isKlaviyoNotification: true, isDismissal: false, pushAction: nil
        )
        assertPayload(plugin.cachedOpenedNotification, openedPayload(klaviyoUserInfo))
        assertPayload(plugin.initialPushNotification, openedPayload(klaviyoUserInfo))
    }

    func testKlaviyoTapWhileRunningIsCachedButNotALaunchTap() {
        let plugin = KlaviyoFlutterSdkPlugin()
        plugin.hasBecomeActive = true
        let action: [String: Any] = ["type": "open_url", "url": "https://example.com"]
        plugin.handleNotificationResponse(
            userInfo: klaviyoUserInfo, isKlaviyoNotification: true, isDismissal: false, pushAction: action
        )
        var expected = openedPayload(klaviyoUserInfo)
        expected["action"] = action
        assertPayload(plugin.cachedOpenedNotification, expected)
        XCTAssertNil(plugin.initialPushNotification)
    }

    func testNonKlaviyoTapAtLaunchIsIgnoredAndLeavesLaunchSlotOpen() {
        let plugin = KlaviyoFlutterSdkPlugin()
        var actionEvaluated = false
        plugin.handleNotificationResponse(
            userInfo: otherUserInfo,
            isKlaviyoNotification: false,
            isDismissal: false,
            pushAction: { actionEvaluated = true; return nil }()
        )
        XCTAssertFalse(actionEvaluated)
        XCTAssertNil(plugin.cachedOpenedNotification)
        XCTAssertNil(plugin.initialPushNotification)

        plugin.handleNotificationResponse(
            userInfo: klaviyoUserInfo, isKlaviyoNotification: true, isDismissal: false, pushAction: nil
        )
        assertPayload(plugin.initialPushNotification, openedPayload(klaviyoUserInfo))
    }

    func testNonKlaviyoTapAndDismissKeepCachedKlaviyoOpen() {
        let plugin = KlaviyoFlutterSdkPlugin()
        plugin.hasBecomeActive = true
        plugin.handleNotificationResponse(
            userInfo: klaviyoUserInfo, isKlaviyoNotification: true, isDismissal: false, pushAction: nil
        )
        plugin.handleNotificationResponse(
            userInfo: otherUserInfo, isKlaviyoNotification: false, isDismissal: false, pushAction: nil
        )
        plugin.handleNotificationResponse(
            userInfo: otherUserInfo, isKlaviyoNotification: false, isDismissal: true, pushAction: nil
        )
        assertPayload(plugin.cachedOpenedNotification, openedPayload(klaviyoUserInfo))
        XCTAssertNil(plugin.initialPushNotification)
    }

    func testNonKlaviyoTapAndDismissKeepCachedPushAction() {
        let plugin = KlaviyoFlutterSdkPlugin()
        plugin.hasBecomeActive = true
        let action: [String: Any] = ["type": "open_url", "url": "https://example.com"]
        plugin.handleNotificationResponse(
            userInfo: klaviyoUserInfo, isKlaviyoNotification: true, isDismissal: false, pushAction: action
        )
        plugin.handleNotificationResponse(
            userInfo: otherUserInfo, isKlaviyoNotification: false, isDismissal: false, pushAction: nil
        )
        plugin.handleNotificationResponse(
            userInfo: otherUserInfo, isKlaviyoNotification: false, isDismissal: true, pushAction: nil
        )
        assertPayload(plugin.cachedOpenedNotification?["action"] as? [String: Any], action)
    }

    func testKlaviyoDismissClearsCachedOpen() {
        let plugin = KlaviyoFlutterSdkPlugin()
        plugin.handleNotificationResponse(
            userInfo: klaviyoUserInfo, isKlaviyoNotification: true, isDismissal: false, pushAction: nil
        )
        plugin.handleNotificationResponse(
            userInfo: klaviyoUserInfo, isKlaviyoNotification: true, isDismissal: true, pushAction: nil
        )
        XCTAssertNil(plugin.cachedOpenedNotification)
        assertPayload(plugin.initialPushNotification, openedPayload(klaviyoUserInfo))
    }

    func testBackgroundChannelStaysWithFirstHandlerUntilItsEngineDetaches() {
        let plugin = KlaviyoFlutterSdkPlugin.shared
        let previousChannel = plugin.backgroundChannel
        let previousRegistration = plugin.isBackgroundHandlerRegistered
        let first = TestRegistrar()
        let second = TestRegistrar()
        defer {
            first.detach()
            second.detach()
            plugin.backgroundChannel = previousChannel
            plugin.isBackgroundHandlerRegistered = previousRegistration
        }
        plugin.backgroundChannel = nil
        plugin.isBackgroundHandlerRegistered = false

        KlaviyoFlutterSdkPlugin.register(with: first)
        first.registerBackgroundHandler()
        KlaviyoFlutterSdkPlugin.register(with: second)
        plugin.backgroundChannel?.invokeMethod("handleBackgroundPushData", arguments: nil)
        XCTAssertEqual(first.binaryMessenger.sentChannels, ["klaviyo_sdk_background"])
        XCTAssertTrue(second.binaryMessenger.sentChannels.isEmpty)

        second.registerBackgroundHandler()
        plugin.backgroundChannel?.invokeMethod("handleBackgroundPushData", arguments: nil)
        XCTAssertEqual(
            first.binaryMessenger.sentChannels,
            ["klaviyo_sdk_background", "klaviyo_sdk_background"]
        )
        XCTAssertTrue(second.binaryMessenger.sentChannels.isEmpty)

        first.detach()
        XCTAssertNil(plugin.backgroundChannel)
        XCTAssertFalse(plugin.isBackgroundHandlerRegistered)

        second.registerBackgroundHandler()
        plugin.backgroundChannel?.invokeMethod("handleBackgroundPushData", arguments: nil)
        XCTAssertEqual(second.binaryMessenger.sentChannels, ["klaviyo_sdk_background"])
    }
}

private final class TestRegistrar: NSObject, FlutterPluginRegistrar {
    let binaryMessenger = TestMessenger()
    private var publishedValue: NSObject?
    var viewController: UIViewController? {
        nil
    }

    func messenger() -> FlutterBinaryMessenger {
        binaryMessenger
    }

    func textures() -> FlutterTextureRegistry {
        fatalError("No textures in this test")
    }

    func register(_ factory: FlutterPlatformViewFactory, withId factoryId: String) {}
    func register(
        _ factory: FlutterPlatformViewFactory,
        withId factoryId: String,
        gestureRecognizersBlockingPolicy: FlutterPlatformViewGestureRecognizersBlockingPolicy
    ) {}
    func publish(_ value: NSObject) {
        publishedValue = value
    }

    func valuePublished(byPlugin pluginKey: String) -> NSObject? {
        publishedValue
    }

    func addApplicationDelegate(_ delegate: FlutterPlugin) {}
    func addSceneDelegate(_ delegate: FlutterSceneLifeCycleDelegate) {}
    func lookupKey(forAsset asset: String) -> String {
        asset
    }

    func lookupKey(forAsset asset: String, fromPackage package: String) -> String {
        asset
    }

    func addMethodCallDelegate(_ delegate: FlutterPlugin, channel: FlutterMethodChannel) {
        channel.setMethodCallHandler { call, reply in delegate.handle?(call, result: reply) }
    }

    func registerBackgroundHandler() {
        let call = FlutterMethodCall(methodName: "registerBackgroundPushDataHandler", arguments: nil)
        let message = FlutterStandardMethodCodec.sharedInstance().encode(call)
        binaryMessenger.handlers["klaviyo_sdk"]?(message) { _ in }
    }

    func detach() {
        _ = publishedValue?.perform(NSSelectorFromString("detachFromEngineForRegistrar:"), with: self)
        publishedValue = nil
    }
}

private final class TestMessenger: NSObject, FlutterBinaryMessenger {
    var handlers: [String: FlutterBinaryMessageHandler] = [:]
    private(set) var sentChannels: [String] = []

    func send(onChannel channel: String, message: Data?) {
        sentChannels.append(channel)
    }

    func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply?) {
        send(onChannel: channel, message: message)
    }

    func setMessageHandlerOnChannel(
        _ channel: String,
        binaryMessageHandler handler: FlutterBinaryMessageHandler?
    ) -> FlutterBinaryMessengerConnection {
        handlers[channel] = handler
        return 1
    }

    func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}
}
