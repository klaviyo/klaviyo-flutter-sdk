// swift-tools-version: 5.9
import Foundation
import PackageDescription

/// The host app's Info.plist files, read from disk on first use.
enum HostApp {
    static let infoPlists: [[String: Any]] = {
        guard let root = findRoot() else { return [] }
        let iosDir = root.appendingPathComponent("ios")
        let declared = declaredInfoPlists(iosDir: iosDir).compactMap(load)
        if !declared.isEmpty { return declared }
        return [iosDir.appendingPathComponent("Runner/Info.plist")].compactMap(load)
    }()

    private static func load(_ file: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    private static func contents(of directory: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.sorted() ?? []
    }

    /// The nearest folder holding a pubspec.yaml and an Xcode project in ios/, above
    /// this manifest or else above the working directory. Flutter links the plugin into
    /// the app's ios/ folder, so `#file` must keep its symlinks.
    private static func findRoot() -> URL? {
        let starts = [
            URL(fileURLWithPath: #file).deletingLastPathComponent(),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        ]
        for start in starts {
            var directory = start
            while directory.path != "/" {
                let pubspec = directory.appendingPathComponent("pubspec.yaml")
                let iosDir = directory.appendingPathComponent("ios")
                if FileManager.default.fileExists(atPath: pubspec.path),
                   contents(of: iosDir).contains(where: { $0.hasSuffix(".xcodeproj") }) {
                    return directory
                }
                directory = directory.deletingLastPathComponent()
            }
        }
        return nil
    }

    /// Every file named by an INFOPLIST_FILE setting in the Xcode projects and in ios/Flutter/*.xcconfig.
    private static func declaredInfoPlists(iosDir: URL) -> [URL] {
        let flutterDir = iosDir.appendingPathComponent("Flutter")
        let settingsFiles = contents(of: iosDir).filter { $0.hasSuffix(".xcodeproj") }
            .map { iosDir.appendingPathComponent($0).appendingPathComponent("project.pbxproj") }
            + contents(of: flutterDir).filter { $0.hasSuffix(".xcconfig") }
            .map { flutterDir.appendingPathComponent($0) }

        var paths = Set<String>()
        for file in settingsFiles {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for line in text.components(separatedBy: .newlines) {
                let setting = line.trimmingCharacters(in: .whitespaces)
                guard setting.hasPrefix("INFOPLIST_FILE"),
                      let equals = setting.firstIndex(of: "=") else { continue }
                var path = setting[setting.index(after: equals)...]
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \t\";"))
                for root in ["$(SRCROOT)/", "$(PROJECT_DIR)/", "${SRCROOT}/", "${PROJECT_DIR}/"]
                    where path.hasPrefix(root) {
                    path.removeFirst(root.count)
                }
                paths.insert(path)
            }
        }
        return paths.sorted().flatMap { matches(for: $0, in: iosDir) }
    }

    /// The files a setting can mean. A build variable in the file name, as in
    /// `Info-$(CONFIGURATION).plist`, matches any text.
    private static func matches(for path: String, in iosDir: URL) -> [URL] {
        let file = path.hasPrefix("/") ? URL(fileURLWithPath: path) : iosDir.appendingPathComponent(path)
        let name = file.lastPathComponent
        guard let opening = name.firstIndex(of: "$"),
              let closing = name.lastIndex(where: { $0 == ")" || $0 == "}" }),
              opening < closing else { return [file] }
        let prefix = name[..<opening]
        let suffix = name[name.index(after: closing)...]
        let directory = file.deletingLastPathComponent()
        return contents(of: directory)
            .filter { $0.hasPrefix(prefix) && $0.hasSuffix(suffix) && $0.hasSuffix(".plist") }
            .map { directory.appendingPathComponent($0) }
    }
}

/// Whether to link a module: the environment variable, or else the key in the
/// app's Info.plist (a boolean, or the string "true" or "false"), or else `defaultValue`.
/// If the app has several Info.plist files, one that says true wins over one that says false.
func isIncluded(_ setting: String, default defaultValue: Bool) -> Bool {
    if let value = ProcessInfo.processInfo.environment[setting], !value.isEmpty {
        return defaultValue ? value != "false" : value == "true"
    }
    let values = HostApp.infoPlists.compactMap { plist -> Bool? in
        if let text = plist[setting] as? String { return ["true": true, "false": false][text] }
        return plist[setting] as? Bool
    }
    if values.contains(true) { return true }
    return values.isEmpty ? defaultValue : false
}

let includeForms = isIncluded("KLAVIYO_INCLUDE_FORMS", default: true)
let includeLocation = isIncluded("KLAVIYO_INCLUDE_LOCATION", default: false)
let includeInbox = isIncluded("KLAVIYO_INCLUDE_INBOX", default: false)

var pluginDependencies: [Target.Dependency] = [
    .product(name: "FlutterFramework", package: "FlutterFramework"),
    .product(name: "KlaviyoSwift", package: "klaviyo-swift-sdk")
]
if includeForms {
    pluginDependencies.append(.product(name: "KlaviyoForms", package: "klaviyo-swift-sdk"))
}

if includeLocation {
    pluginDependencies.append(.product(name: "KlaviyoLocation", package: "klaviyo-swift-sdk"))
}

if includeInbox {
    pluginDependencies.append(.product(name: "KlaviyoInbox", package: "klaviyo-swift-sdk"))
}

let package = Package(
    name: "klaviyo_flutter_sdk",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "klaviyo-flutter-sdk", targets: ["klaviyo_flutter_sdk"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
        .package(
            url: "https://github.com/klaviyo/klaviyo-swift-sdk",
            exact: "5.8.0"
        )
    ],
    targets: [
        .target(
            name: "klaviyo_flutter_sdk",
            dependencies: pluginDependencies,
            resources: [
                .process("klaviyo-sdk-configuration.plist")
            ]
        )
    ]
)
