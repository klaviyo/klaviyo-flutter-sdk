// swift-tools-version: 5.9
import Foundation
import PackageDescription

/// Set KLAVIYO_INCLUDE_FORMS=false in the build environment to leave out KlaviyoForms.
let includeForms = ProcessInfo.processInfo.environment["KLAVIYO_INCLUDE_FORMS"] != "false"
/// Set KLAVIYO_INCLUDE_LOCATION=true in the build environment to link KlaviyoLocation.
let includeLocation = ProcessInfo.processInfo.environment["KLAVIYO_INCLUDE_LOCATION"] == "true"
/// Set KLAVIYO_INCLUDE_INBOX=true in the build environment to link KlaviyoInbox.
let includeInbox = ProcessInfo.processInfo.environment["KLAVIYO_INCLUDE_INBOX"] == "true"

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
