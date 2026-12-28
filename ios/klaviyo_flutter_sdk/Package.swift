// swift-tools-version: 5.9
import Foundation
import PackageDescription

/// Set KLAVIYO_INCLUDE_INBOX=true in the build environment to link KlaviyoInbox.
let includeInbox = ProcessInfo.processInfo.environment["KLAVIYO_INCLUDE_INBOX"] == "true"

var pluginDependencies: [Target.Dependency] = [
    .product(name: "FlutterFramework", package: "FlutterFramework"),
    .product(name: "KlaviyoSwift", package: "klaviyo-swift-sdk"),
    .product(name: "KlaviyoForms", package: "klaviyo-swift-sdk"),
    .product(name: "KlaviyoLocation", package: "klaviyo-swift-sdk")
]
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
            revision: "799b1b1eae8c841ac0ae21216affebcf664d250a"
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
