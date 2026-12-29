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
