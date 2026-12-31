# AI Agent Guidelines

Assume the role of an experienced Flutter/Dart SDK engineer familiar with Flutter plugins, platform channels, CocoaPods, and Gradle.
Prioritize code quality, maintainability, and reuse — search for existing implementations before adding new ones.
Keep the 3rd-party developer integration experience smooth and simple.

## Overview

This is the Flutter SDK for Klaviyo, a marketing automation platform. It is a Flutter plugin that wraps
Klaviyo's native iOS (KlaviyoSwift) and Android (klaviyo-android-sdk) SDKs via platform channels.
Every feature must have parity across both platforms. The SDK provides analytics, push notifications,
in-app messaging (forms), and geofencing.

## Common Commands

On Linux x86_64, run build and test commands through the Nix dev shell from the repo root, e.g.
`nix develop path:scripts/nix --command make check`.

Builds go through the example app — there is no standalone build for the plugin itself.
Use `--no-codesign` for iOS: `cd example && flutter build ios --no-codesign`

The `Makefile` mirrors the CI gates; `make help` lists targets.

- `make setup` installs Flutter, JDK 17, the Android SDK, ktlint and SwiftLint into `~/.cache/klaviyo-flutter-sdk-tools` (Linux x86_64, no root). The Makefile puts them on `PATH`.
- `make check` runs every Linux CI gate except the example APK build (`make build-android`): Dart format, `flutter analyze`, ktlint, SwiftLint, Dart unit tests and Kotlin unit tests.
- `make test-android` runs the plugin's Kotlin JVM unit tests (`android/src/test/kotlin`) through the example app's Gradle project.
- `make build-android` builds the example debug APK; it needs `example/android/app/google-services.json` (CI writes a dummy one).

iOS builds and device tests can't run on Linux. Push the branch and read the `build-ios` workflow result with `gh run list --branch <branch>` and `gh run view <run-id> --log-failed`.

### Branching

Branch format: `<initials>/<ticket-id>/<short-description>` (e.g. `ab/MAGE-123/fix-push-token`).

### Commits & Pull Requests

When committing, pushing, or opening pull requests:

- Keep commit messages concise
- Open pull requests in **draft** mode first unless otherwise directed
- Use the PR template at `.github/pull_request_template.md`
- Include a brief changelog and test plan with reproducible steps

## Architecture Overview

The plugin follows a three-layer pattern: Dart API → platform bridge → native plugin → native Klaviyo SDK.
Push/form events flow back via `EventChannel` streams.

- `lib/klaviyo_flutter_sdk.dart` — public barrel file, all exports go here
- `lib/src/klaviyo_sdk.dart` — `KlaviyoSDK` singleton, the public API entry point
- `lib/src/services/klaviyo_native_wrapper.dart` — MethodChannel `"klaviyo_sdk"` + EventChannel `"klaviyo_events"`
- `lib/src/models/` — data classes (`KlaviyoProfile`, `KlaviyoEvent`, etc.)
- `ios/klaviyo_flutter_sdk/Sources/klaviyo_flutter_sdk/KlaviyoFlutterSdkPlugin.swift` — `FlutterPlugin` wrapping KlaviyoSwift
- `android/src/main/kotlin/com/klaviyo/klaviyo_flutter_sdk/KlaviyoFlutterSdkPlugin.kt` — `FlutterPlugin` wrapping klaviyo-android-sdk

Native SDK versions are pinned in two places — keep them in sync when bumping:
- **iOS**: `ios/klaviyo_flutter_sdk.podspec` — `KlaviyoSwift X.Y.Z` (exact pin)
- **Android**: `android/build.gradle.kts` — `klaviyoSdkVersion = "X.Y.Z"`

Optional features controlled by host app build properties:
- **Forms** (`klaviyoIncludeForms`): defaults to **true**
- **Geofencing** (`klaviyoIncludeLocation`): defaults to **false**, opt-in

### Code Style

The project enforces code style via pre-commit hooks (`.pre-commit-config.yaml`).

Key lint rules (`analysis_options.yaml`):
- `require_trailing_commas: true` — the formatter won't add them, the analyzer will flag them
- `avoid_print: true` — use `package:logging` instead (see `klaviyo_sdk.dart` for the pattern)
- `prefer_const_constructors: true`

### Native SDK Development

To test against a local native SDK build:
- **iOS**: Run `scripts/configure-sdk.sh --ios-local ../klaviyo-swift-sdk` (or `--ios-branch` / `--ios-commit`). It points `ios/klaviyo_flutter_sdk/Package.swift` and the example's Xcode project at that source; `--ios-version X.Y.Z` puts the release pin back.
- **Android**: Run `scripts/configure-sdk.sh --android-local ../klaviyo-android-sdk` (or `--android-branch` / `--android-commit`). A local path appends an `includeBuild()` block to `example/android/settings.gradle.kts`; a branch or commit rewrites `klaviyoSdkVersion` in `android/build.gradle.kts` to a JitPack ref. `--android-version X.Y.Z` puts the release pin back and removes the `includeBuild()` block.

### Gotchas

- **Version sync**: changing `pubspec.yaml` version triggers `scripts/sync_version.sh` via pre-commit hook, which updates the iOS plist, the example app's `pubspec.yaml`, and `MARKETING_VERSION` in the example app's Xcode project. Use `scripts/bump_version.sh` to update all version references at once.
- **Example iOS app uses Swift Package Manager, not CocoaPods**: `klaviyo-swift-sdk` is a package dependency of `example/ios/Runner.xcodeproj` (the `XCRemoteSwiftPackageReference "klaviyo-swift-sdk"` in `project.pbxproj`, whose requirement must match `ios/klaviyo_flutter_sdk/Package.swift`; `.github/scripts/check-native-pins.sh` checks this). Its lockfile, `example/ios/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved`, is committed and pins the iOS SDK the published example app ships with. `scripts/configure-sdk.sh` rewrites both manifests and drops the `klaviyo-swift-sdk` pin from `Package.resolved`; the next `flutter build ios` re-resolves it. Commit the regenerated lockfile for a released version only, never one pointing at a branch, commit or local checkout.
- `BufferedBroadcastStreamController` (`lib/src/utils/buffered_broadcast_stream_controller.dart`) exists because native events (push tokens, notifications) can fire before Dart listeners are attached. Don't replace it with a plain `StreamController.broadcast`.
- **Android minification**: before a release, check that new or changed Android code still works after minification on both AGP 8 and AGP 9. AGP 9 sets `android.r8.strictFullModeForKeepRules=true`, so a `-keep` with no member spec no longer keeps constructors. On each AGP version, build a minified release of the example or test app, use the new feature, and grep logcat for `NoSuchMethodException`, `ClassNotFoundException` and `Failed to create an instance`. If something was stripped, add a keep rule with a member spec to `android/consumer-rules.pro`. Known cases: `androidx.work.impl.WorkDatabase_Impl` (MAGE-1199) and `com.klaviyo.inbox.InboxDatabase_Impl` (MAGE-2005).

## Example app deployment

`.github/workflows/publish-example.yml` ships the example app to the Play internal track and TestFlight on pushes to `master`/`rel/**`, published releases, `workflow_dispatch`, and same-repo PRs labeled `deploy-example-app[:android|:ios]`. Unit tests and lint gate every deploy. Deploys skip until the store secrets exist. Uploads go through fastlane lanes in `example/ios/fastlane` and `example/android/fastlane`. Setup and secrets: `.github/scripts/README.md`.

### UI test IDs

- Every new interactive or asserted-on control in the example app gets a snake_case test ID via `TestId` (`example/lib/widgets/test_id.dart`), which sets `Semantics(identifier:)` and a `ValueKey`.
- Check the existing names before adding an ID. If the control also exists in the other Klaviyo SDK example apps, reuse its shared name (e.g. `push_request_permission_button`, `build_info_button`).
- When you rename or remove a control, update its ID and every test or automation that references it (e.g. `example/test/test_ids_test.dart`).

## Code Review

CodeRabbit is active on this repo and auto-reviews PRs. It reads this file as a code guidelines
source. When performing code reviews, avoid re-surfacing findings CodeRabbit may have already flagged.
If you notice patterns worth encoding as review guidance, suggest adding them to `.coderabbit.yaml`.
