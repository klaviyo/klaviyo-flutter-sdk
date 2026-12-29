import Flutter
import Foundation
import os

/// Compares the KLAVIYO_INCLUDE_* keys in the app's Info.plist with the modules in this build.
enum ModuleCheck {
    struct Module {
        let setting: String
        let name: String
        let feature: String
        let isLinked: Bool
    }

    /// A feature whose methods return an error when its module is not in the build.
    enum Feature {
        case forms
        case geofencing
        case inbox

        var error: FlutterError {
            switch self {
            case .forms:
                return Self.error(
                    code: "FORMS_NOT_AVAILABLE", feature: "In-app forms",
                    module: "KlaviyoForms", setting: "KLAVIYO_INCLUDE_FORMS"
                )
            case .geofencing:
                return Self.error(
                    code: "GEOFENCING_NOT_AVAILABLE", feature: "Geofencing",
                    module: "KlaviyoLocation", setting: "KLAVIYO_INCLUDE_LOCATION"
                )
            case .inbox:
                return Self.error(
                    code: "INBOX_UNAVAILABLE", feature: "Mobile Inbox",
                    module: "KlaviyoInbox", setting: "KLAVIYO_INCLUDE_INBOX"
                )
            }
        }

        private static func error(
            code: String, feature: String, module: String, setting: String
        ) -> FlutterError {
            FlutterError(
                code: code,
                message: "\(feature) won't work: the \(module) module is not in this build. " +
                    "Swift Package Manager: set \(setting) to true in Info.plist, " +
                    "or as an environment variable for the build. " +
                    "Then run `rm -rf ~/Library/Caches/org.swift.swiftpm/manifests`, " +
                    "`flutter clean` and `flutter pub get`, and build again. " +
                    "CocoaPods: set ENV['\(setting)'] = 'true' in your Podfile, then run pod install.",
                details: nil
            )
        }
    }

    /// The error for a call to a feature that is not in the build. Also logs it.
    static func unavailableError(_ feature: Feature) -> FlutterError {
        let error = feature.error
        Logger.klaviyoFlutterSDK.error("\(error.message ?? error.code, privacy: .public)")
        return error
    }

    struct Mismatch: Equatable {
        let isMissing: Bool
        let message: String
    }

    static var modules: [Module] {
        #if canImport(KlaviyoForms)
        let forms = true
        #else
        let forms = false
        #endif
        #if canImport(KlaviyoLocation)
        let location = true
        #else
        let location = false
        #endif
        #if canImport(KlaviyoInbox)
        let inbox = true
        #else
        let inbox = false
        #endif
        return [
            Module(
                setting: "KLAVIYO_INCLUDE_FORMS", name: "KlaviyoForms",
                feature: "In-app forms", isLinked: forms
            ),
            Module(
                setting: "KLAVIYO_INCLUDE_LOCATION", name: "KlaviyoLocation",
                feature: "Geofencing", isLinked: location
            ),
            Module(
                setting: "KLAVIYO_INCLUDE_INBOX", name: "KlaviyoInbox",
                feature: "Mobile Inbox", isLinked: inbox
            )
        ]
    }

    static func mismatches(infoPlist: [String: Any], modules: [Module]) -> [Mismatch] {
        modules.compactMap { module in
            guard let wanted = flag(infoPlist[module.setting]), wanted != module.isLinked else { return nil }
            let problem = wanted
                ? "\(module.setting) is true in Info.plist, but \(module.name) is not in this build. " +
                "\(module.feature) won't work."
                : "\(module.setting) is false in Info.plist, but \(module.name) is in this build."
            let message = "\(problem) \(fix(for: module.setting, wanted: wanted))"
            return Mismatch(isMissing: wanted, message: message)
        }
    }

    /// Logs each mismatch, even while Klaviyo logging is off.
    static func logMismatches() {
        let logger = Logger(subsystem: "com.klaviyo.flutter", category: "KlaviyoFlutterSDK")
        for mismatch in mismatches(infoPlist: Bundle.main.infoDictionary ?? [:], modules: modules) {
            if mismatch.isMissing {
                logger.error("\(mismatch.message, privacy: .public)")
            } else {
                logger.warning("\(mismatch.message, privacy: .public)")
            }
        }
    }

    private static func flag(_ value: Any?) -> Bool? {
        if let text = value as? String { return ["true": true, "false": false][text] }
        return value as? Bool
    }

    private static func fix(for setting: String, wanted: Bool) -> String {
        #if SWIFT_PACKAGE
        return """
        If you set the \(setting) environment variable for this build on purpose, ignore this message: \
        the variable overrides Info.plist. Otherwise the build used an old setting. \
        Run these commands in your app's folder, then build again:
          rm -rf ~/Library/Caches/org.swift.swiftpm/manifests
          flutter clean
          flutter pub get
        """
        #else
        return "CocoaPods doesn't read this key from Info.plist. " +
            "Set ENV['\(setting)'] = '\(wanted)' in your Podfile, then run pod install."
        #endif
    }
}
