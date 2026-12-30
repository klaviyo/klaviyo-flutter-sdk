# Changelog

## 1.0.0 (Unreleased)

### Breaking

- **iOS: minimum deployment target raised from 13.0 to 15.0** — `Package.swift` and the podspec now declare iOS 15.0, matching the README. Apps must set their iOS deployment target to 15.0 or higher. iOS 15 runs on every device that runs iOS 13 (iPhone 6s and newer), so no devices are dropped. The plugin's iOS 13 code paths are gone; logging that used to be skipped below iOS 14 now always runs.

These APIs are removed. Most were deprecated in 0.6.0. See the [Migration Guide](MIGRATION_GUIDE.md#migrating-to-v100) for replacements.

- **`KlaviyoSDK.handlePushNotificationReceived` and `KlaviyoSDK.handlePushNotificationOpened`** are removed. They only logged a message; push tracking is automatic.
- **The `Klaviyo` compatibility class** (`Klaviyo.instance`, from the `klaviyo_flutter` community package) is removed. Use `KlaviyoSDK()`; [MIGRATION.md](MIGRATION.md) maps each method.
- **`KlaviyoSDK.onFormEvent`** is removed. Use `onFormLifecycleEvent`, which emits typed `FormLifecycleEvent`s.
- **`KlaviyoSDK.dispose()`** is removed. To stop supplying tokens for personalized forms, call `await KlaviyoSDK().unregisterAuthTokenProvider()`. Otherwise, delete the call.
- **`KlaviyoNativeWrapper` is no longer exported**, along with its `dispose()` and `track()`. Use `KlaviyoSDK`.
- **`KlaviyoSDK.setLogLevel` and the `KlaviyoLogLevel` enum** are removed. Use `setLoggingEnabled(bool)`, and on Android the `com.klaviyo.core.log_level` manifest meta-data for native verbosity.
- **`KlaviyoSDK.onPushNotification` and `KlaviyoSDK.onPushAction` are removed, along with `KlaviyoPushAction`, `OpenWebUrl` and `ActionButtonTapped`.** Use `onPushToken`, `onPushOpened` and `onPushData`. The native plugins no longer send a separate `push_action_button_tapped` or `push_open_web_url` event, because only `onPushAction` read it. The same tap is still carried under `action` on the `push_notification_opened` event that `onPushOpened` reads.
- **The nine `KlaviyoException` subclasses are removed**: `KlaviyoNotInitializedException`, `KlaviyoInvalidApiKeyException`, `KlaviyoNetworkException`, `KlaviyoProfileException`, `KlaviyoEventException`, `KlaviyoPushException`, `KlaviyoFormException`, `KlaviyoConfigurationException` and `KlaviyoPermissionException`. Apart from one internal not-initialized check, which now throws `KlaviyoException`, the SDK never threw them. Catch `KlaviyoException`.
- **`KlaviyoException.originalError` is now `Object?`** instead of `dynamic`.
- **The public package exports only `AuthTokenProvider` from `auth_token.dart`.** `ClassifiedProviderError`, `classifyAuthTokenProviderError` and `parseAuthTokenRequestedEventId` are internal.
- **`InAppFormConfig.copyWith` no longer takes `isInfinite`.** Passing a duration makes the copy finite, a call with no arguments keeps the original timeout (including infinite), and `InAppFormConfig.infinite()` makes an infinite config. The `isInfinite` getter stays.
- **`KlaviyoSDK.apiKey` is removed.** The native SDKs own the API key.
- **The deprecated `KlaviyoProfile` constructor parameters `id`, `address1`, `address2`, `region`, `latitude` and `longitude` are removed.** Use `externalId`, and pass address and coordinates through `location: KlaviyoLocation(...)`. `KlaviyoLocation.latitude` and `longitude` are `double`, not `String`.
- **Public data classes are now `final`.** `KlaviyoProfile`, `KlaviyoLocation`, `KlaviyoEvent`, `KlaviyoSubscription`, `KlaviyoSubscriptionChannels`, `InAppFormConfig`, `Geofence`, `FormShown`, `FormDismissed`, `FormCtaClicked`, `KlaviyoPushOpened`, `KlaviyoPushButton` and `KlaviyoPushData` can no longer be extended, implemented or mixed in outside the package. Construct them instead. This lets later 1.x releases add fields without breaking your code.
- **The Mobile Inbox data classes are now `final`.** `InboxMessage`, `InboxMessageDelivery`, `InboxMessageState`, `InboxPage`, `InboxFilter`, `InboxAction`, `InboxBadge`, `InboxMedia`, `InboxDestination`, `InboxDestinationType`, `PushContent`, `UnknownContent` and `KlaviyoInboxException` can no longer be extended or implemented outside the package. Construct them instead.

### Changed

- **`KlaviyoSDK` methods called before `initialize` no longer throw.** They go to the native SDK, which may ignore them. Both platforms ignore early profile changes. iOS keeps an early push token; Android doesn't. `registerForPushNotifications` and `registerAuthTokenProvider` now also start delivering native events to Dart. `isInitialized` still tells you whether `initialize` has succeeded.

### Bug Fixes

- **iOS: `onPushOpened` and `getInitialPushNotification()` now receive only Klaviyo notification taps, as on Android.** Before, taps on other providers' pushes and local notifications also reached them, so apps had to filter with `isKlaviyoNotification`. Klaviyo open tracking was not affected. Keep forwarding every `didReceive` response to the plugin.

### Fixed

- **`KlaviyoException.code` and `originalError` are now filled in when a native call fails**, for example a bad token in `setPushToken` or a blank list ID in `createSubscription`. See [Exceptions](README.md#exceptions).

### Platform Support

- **iOS**: Minimum deployment target 15.0

## 0.7.0 (Unreleased)

### Added

- **Mobile Inbox.** Show the Klaviyo pushes a device has received in an inbox screen you build. The SDK stores the messages on the device and never renders UI. See [Mobile Inbox](README.md#mobile-inbox). ([Mobile Inbox (klaviyo-flutter-sdk#259)](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/259))
- **Mobile Inbox is opt-in on every platform.** On Android, set `klaviyoIncludeInbox=true` in `android/gradle.properties`. On iOS, set `KLAVIYO_INCLUDE_INBOX=true` in `ios/Podfile` (CocoaPods) or in the build environment (Swift Package Manager), and add `KlaviyoInboxExtension` to your Notification Service Extension. Without the switch, inbox calls throw a `KlaviyoInboxException` with `KlaviyoInboxErrorReason.unavailable`.
- `fetchInboxPage` returns one page of messages, newest first, with read, archived and `types` filters and cursor paging. `fetchInboxUnreadCount` returns the count for an inbox badge.
- `updateInboxMessageState`, `updateInboxMessageStatesByIds` and `updateInboxMessageStates` mark one message, a list of IDs, or every message matching an `InboxFilter` as read, unread, archived or unarchived. `clearInbox` removes messages from the device. Read and archived state stay on the device.
- `trackInboxMessageClick` records a **Clicked Inbox Message** event. The `inboxChanged` stream fires when the inbox may have changed.
- `InboxMessage` has an envelope and typed `content`: `PushContent` carries a push's actions and custom data, and `UnknownContent` keeps types this version doesn't know.

### Changed

- **Updated native iOS SDK to 5.8.0**. See [klaviyo-swift-sdk 5.8.0](https://github.com/klaviyo/klaviyo-swift-sdk/releases/tag/5.8.0).
- **Updated native Android SDK to 4.8.0**. See [klaviyo-android-sdk 4.8.0](https://github.com/klaviyo/klaviyo-android-sdk/releases/tag/4.8.0).
- **iOS: Swift Package Manager is the recommended install path.** It needs Flutter 3.41 or later. CocoaPods keeps working through Klaviyo's CocoaPods source until the May 2027 release; after that, new native iOS fixes ship only through Swift Package Manager. See [iOS Setup](README.md#ios-setup) and the [migration guide](MIGRATION_GUIDE.md#migrating-to-v070).
- **`KlaviyoProfile` and `KlaviyoEvent` equality now includes `properties`.** `==` and `hashCode` compare `properties` deeply, including nested maps and lists. Two profiles or events that differ only in `properties` used to be equal; now they are not. Null `properties` and an empty map are not equal. The SDK now depends on `package:collection`.

### Fixed

- **Android: Mobile Inbox now stores pushes in minified release builds on AGP 9.** R8 removed the constructor of the inbox's Room database, so inbox pushes displayed but never showed up in the inbox. The plugin now ships a keep rule for it, so apps don't need their own.

## 0.6.1

### Fixed

- Android: release builds on AGP 9 with R8 no longer crash at launch with `Failed to create an instance of class androidx.work.impl.WorkDatabase`. The plugin now ships a keep rule for WorkManager's database, so apps don't need their own.

## 0.6.0

### Breaking Changes

- Push data now routes to `onPushData` in the foreground or `onBackgroundPushData` in the background. Register a handler with `onBackgroundPushData` to keep receiving background push data. Without a handler, background data is dropped. See the [migration guide](MIGRATION_GUIDE.md#migrating-to-v060).
- Legacy `onPushNotification` emits `silent_push_received` only for qualifying foreground pushes, now including visible pushes with key/value pairs. It no longer emits background push data.
- **iOS (CocoaPods): add Klaviyo's CocoaPods source to `ios/Podfile`.** Version 0.6.0 needs native iOS SDK 5.7.0, which CocoaPods trunk does not carry. Add `source 'https://github.com/klaviyo/klaviyo-swift-sdk.git'` and `source 'https://cdn.cocoapods.org/'` at the top of `ios/Podfile`, and use the same source for a `KlaviyoSwiftExtension` pod. Swift Package Manager apps are unaffected. See the [migration guide](MIGRATION_GUIDE.md).

### Added

- Typed `onPushToken`, `onPushOpened` and `onPushData` streams expose token types, tapped actions and push key/value pairs. Token registration failures arrive through `onError`.
- `getInitialPushNotification()` returns the typed launch tap repeatedly until `resetProfile()` clears it, including before initialization. ([Launch tap getter (klaviyo-flutter-sdk#86)](https://github.com/klaviyo/klaviyo-flutter-sdk/issues/86))
- `onBackgroundPushData` runs a registered handler for background push data, including a headless Flutter engine on Android when the process was killed.
- Preview draft forms on a device with `startFormsPreview` or a link handled by `handleFormsPreviewLink`. End the preview with `endFormsPreview`. ([Device forms preview (klaviyo-flutter-sdk#200)](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/200))
- `ProfileProperty` provides constants for standard profile attribute keys.
- Events accept an optional ISO 4217 `valueCurrency`.
- Android supports AGP 9 built-in Kotlin while retaining the `kotlin-android` path for older hosts. ([AGP 9 support (klaviyo-flutter-sdk#190)](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/190))
- Android apps can subclass `KlaviyoFlutterPushService`. Overrides must call `super.onMessageReceived` and `super.onNewToken` to retain SDK handling.

### Changed

- **Updated native iOS SDK to 5.7.0**. See [klaviyo-swift-sdk 5.7.0](https://github.com/klaviyo/klaviyo-swift-sdk/releases/tag/5.7.0).
- **Updated native Android SDK to 4.7.0**. See [klaviyo-android-sdk 4.7.0](https://github.com/klaviyo/klaviyo-android-sdk/releases/tag/4.7.0).
- Qualifying push data includes Klaviyo silent pushes and visible pushes with key/value pairs. Arrival and a later tap are separate data/open events.
- On iOS, forward every remote notification with its fetch completion handler. Foreground visible-push data also uses `willPresent`, with manual forwarding required when an override does not call `super`.
- Buffered opens and actions reach the first subscriber of each stream once. A new open clears an older held action, and `resetProfile()` clears both holds.
- `dispose()` leaves streams open and only unregisters an auth token provider if one is registered. `KlaviyoNativeWrapper.dispose()` is a no-op.
- `setLoggingEnabled(bool)` is the single documented logging switch. The iOS plugin's bridge logs now follow it too.
- SDK logs no longer include push tokens, full push/form payloads or per-call profile identifiers.
- iOS setup now documents SwiftPM, notification service extensions and CocoaPods-only module flags. Unavailable-module messages explain that SwiftPM includes forms and location.
- The Android setup guide documents FCM service routing when using `firebase_messaging`.
- iOS guidance clarifies silent-push delivery after a force quit.

### Deprecated

These APIs are scheduled for removal in 1.0. Use the [migration table](MIGRATION_GUIDE.md#deprecated-apis) for replacements.

- `onPushNotification`: use `onPushToken`, `onPushOpened` and foreground `onPushData`, plus `onBackgroundPushData` for background work.
- `onPushAction`, `KlaviyoPushAction`, `OpenWebUrl` and `ActionButtonTapped`: use `onPushOpened` and `KlaviyoPushOpened`.
- `onFormEvent`: use typed `onFormLifecycleEvent` events.
- `handlePushNotificationReceived` and `handlePushNotificationOpened`: remove these Dart calls. Retain the required native push forwarding.
- `KlaviyoNativeWrapper`: use the public `KlaviyoSDK` API. The wrapper becomes internal in 1.0.
- `KlaviyoSDK.dispose()` and `KlaviyoNativeWrapper.dispose()`: remove calls, or explicitly await `unregisterAuthTokenProvider()` when turning off personalized forms.
- `setLogLevel` and `KlaviyoLogLevel`: use `setLoggingEnabled(bool)` for logging on/off.

### Fixed

- Android FCM rotations reach `onPushToken` independently of automatic native forwarding. The newest undelivered Dart token event is held in memory only until delivery or process death.
- Android push opens and action-button taps that launch the app now reach Dart. Reopening from Recents does not replay the original tap.
- Android web-link taps reach typed `onPushOpened` and legacy `onPushAction`. Undelivered events are held in memory only until delivery or process death.
- Push and form events stay with the primary UI engine when secondary Flutter engines attach, cancel or detach. ([Primary engine delivery (klaviyo-flutter-sdk#189)](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/189))
- iOS notification dismissals no longer emit push-open events. ([Dismiss handling (klaviyo-flutter-sdk#184)](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/184))
- iOS push-data forwarding rejects non-Klaviyo payloads: both entry paths require `_k` at the top level or under `body`, and duplicate foreground callbacks emit once.
- Android host apps using Kotlin Gradle Plugin 1.8 can compile the plugin.
- Standard profile keys accept camelCase and snake_case on both platforms.
- iOS timezone attributes now set the standard field instead of custom properties.
- Tracking links no longer throw before initialization. Android queues a failed pre-init click for retry, while iOS drops it unless native pre-init disk capture is enabled.
- `setProfile` sends custom attributes under `properties`. `fromJson` also accepts the old flat shape, and typed fields win over conflicting standard keys. ([Nested profile properties (klaviyo-flutter-sdk#178)](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/178))
- iOS identifier keys in `setProfileAttribute` and `setProfileProperties` now update email, phone number and external ID instead of custom properties. ([Profile identifiers (klaviyo-flutter-sdk#178)](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/178))
- Standard profile text fields accept numbers and booleans as strings, and coordinates accept numbers or numeric strings. Invalid values are dropped with a warning. ([Profile value conversion (klaviyo-flutter-sdk#178)](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/178))
- Null profile properties are ignored on both platforms rather than sent as JSON null on iOS. ([Null profile properties (klaviyo-flutter-sdk#178)](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/178))
- Conflicts between typed profile fields and `properties` are logged, with the typed field retained. ([Profile property conflicts (klaviyo-flutter-sdk#178)](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/178))
- Nested `DateTime` profile/event values serialize as ISO 8601 strings. Unsupported values are dropped with a warning instead of failing the call. ([Custom value serialization (klaviyo-flutter-sdk#178)](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/178))
- `InAppFormConfig.infinite().copyWith()` preserves its infinite timeout unless explicitly changed.
- Form session timeouts clamp negative durations to zero and round positive sub-second durations up to whole seconds.
- iOS `setBadgeCount` failures are caught and logged instead of escaping as uncaught asynchronous errors.

### Known limitations

- `KlaviyoProfile` and `KlaviyoEvent` equality and hash codes ignore custom properties, as in 0.5.0 and earlier. Compare those properties separately when needed.

### Coming in 1.0

- **iOS: Swift Package Manager becomes the primary install path in 1.0 (December).** CocoaPods trunk is read-only (since Dec 2, 2026), so native iOS releases after 5.6.0 are served from Klaviyo's own CocoaPods source, until the May 2027 release. After that, new native iOS fixes ship only through Swift Package Manager, which needs Flutter 3.41+. Apps on older Flutter versions can keep installing through CocoaPods, but they won't get native iOS updates after that. To switch now, see Flutter's [Swift Package Manager guide for app developers](https://docs.flutter.dev/packages-and-plugins/swift-package-manager/for-app-developers).

## 0.5.0

### Changes

- **Updated native iOS SDK to 5.6.0** — Under-the-hood refactor that removes the vendored TCA dependency and rebuilds the request queue and flush engine. No API or default behavior changes. See [klaviyo-swift-sdk 5.6.0](https://github.com/klaviyo/klaviyo-swift-sdk/releases/tag/5.6.0).

### Platform Support

- **iOS**: Minimum deployment target 13.0, wraps [Klaviyo Swift SDK](https://github.com/klaviyo/klaviyo-swift-sdk) ~> 5.6.0
- **Android**: Minimum SDK version 23, wraps [Klaviyo Android SDK](https://github.com/klaviyo/klaviyo-android-sdk) 4.6.0
- **Flutter**: Minimum Flutter 3.27.0, Dart 3.0.0+

## 0.4.1

### Bug Fixes

- **In-app forms displayed incorrectly over SwiftUI sheets (iOS)** — Forms now present over full screen, so they show correctly over sheets and don't disrupt the host app's content behind them. Fixed in [klaviyo-swift-sdk 5.5.1](https://github.com/klaviyo/klaviyo-swift-sdk/releases/tag/5.5.1). ([#161](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/161))
- **Visual artifact at the top of flyout forms on iOS 26+** — The WKWebView top edge effect is now hidden. Fixed in [klaviyo-swift-sdk 5.5.1](https://github.com/klaviyo/klaviyo-swift-sdk/releases/tag/5.5.1). ([#161](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/161))
- **Geofencing now works in Swift Package Manager apps (iOS)** — The plugin's `Package.swift` didn't link `KlaviyoLocation`, so every geofencing method returned `GEOFENCING_NOT_AVAILABLE` in apps that resolve the plugin through Swift Package Manager, the default for Flutter 3.44+. The Swift package now always links `KlaviyoLocation`. CocoaPods apps still opt in with `KLAVIYO_INCLUDE_LOCATION`. ([#160](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/160))

### Documentation

- Geofencing setup now says iOS apps need `location` under `UIBackgroundModes` in `Info.plist`. Without it, iOS won't allow background location updates, so geofencing won't start. ([#160](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/160))

### Platform Support

- **iOS**: Minimum deployment target 13.0, wraps [Klaviyo Swift SDK](https://github.com/klaviyo/klaviyo-swift-sdk) ~> 5.5.1
- **Android**: Minimum SDK version 23, wraps [Klaviyo Android SDK](https://github.com/klaviyo/klaviyo-android-sdk) 4.6.0
- **Flutter**: Minimum Flutter 3.27.0, Dart 3.0.0+

[Full Changelog](https://github.com/klaviyo/klaviyo-flutter-sdk/compare/0.4.0...0.4.1)

## 0.4.0

### What's New

- **Personalized Forms authentication** — Register an `AuthTokenProvider` with `registerAuthTokenProvider` to supply a fresh JWT for the signed-in user. The native SDKs manage token caching, refresh, and injection into personalized in-app forms. Use `resetProfile` on logout and `unregisterAuthTokenProvider` to turn personalization off. ([#112](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/112))
- **Native SDK upgrade** — Now consuming `KlaviyoSwift ~> 5.5.0` and `klaviyo-android-sdk 4.6.0`, including native support for Personalized Forms authentication. See [iOS 5.5.0](https://github.com/klaviyo/klaviyo-swift-sdk/releases/tag/5.5.0) and [Android 4.6.0](https://github.com/klaviyo/klaviyo-android-sdk/releases/tag/4.6.0) for the native release notes. ([#140](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/140))

### Documentation

- Adds Flutter integration guidance for backend JWT setup, provider requirements, connectivity failures, profile changes, and logout. ([#142](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/142))

### Platform Support

- **iOS**: Minimum deployment target 13.0, wraps [Klaviyo Swift SDK](https://github.com/klaviyo/klaviyo-swift-sdk) ~> 5.5.0
- **Android**: Minimum SDK version 23, wraps [Klaviyo Android SDK](https://github.com/klaviyo/klaviyo-android-sdk) 4.6.0
- **Flutter**: Minimum Flutter 3.27.0, Dart 3.0.0+

## 0.3.1 - 2026-09-04

### Bug Fixes

- **In-app forms stopped triggering after a session timeout (iOS)** — A gap in the forms webview teardown meant events fired on foreground no longer triggered forms once the session had expired. Fixed in [klaviyo-swift-sdk 5.4.1](https://github.com/klaviyo/klaviyo-swift-sdk/releases/tag/5.4.1). ([#136](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/136))

### Platform Support

- **iOS**: Minimum deployment target 13.0, wraps [Klaviyo Swift SDK](https://github.com/klaviyo/klaviyo-swift-sdk) ~> 5.4.1
- **Android**: Minimum SDK version 23, wraps [Klaviyo Android SDK](https://github.com/klaviyo/klaviyo-android-sdk) 4.5.1
- **Flutter**: Minimum Flutter 3.27.0, Dart 3.0.0+

[Full Changelog](https://github.com/klaviyo/klaviyo-flutter-sdk/compare/0.3.0...0.3.1)

## 0.3.0 - 2026-07-28

### What's New

- **Push action events** — New `onPushAction` stream emits typed `KlaviyoPushAction` events (`OpenWebUrl`, `ActionButtonTapped`) when a user taps a Klaviyo push carrying an Open External URL (`open_url`) action or an action button. URLs are forwarded verbatim, including special schemes such as `mailto:`, `tel:`, and `sms:`. On iOS both body `open_url` taps and action-button taps surface; on Android `open_url` is handled externally by the native SDK, so only `deep_link` / `open_app` action-button taps surface.
- **Subscriptions** — New `createSubscription` method subscribes the current profile to a Klaviyo list and records its consent, with per-channel consent types for email, SMS, and WhatsApp. Use `KlaviyoSubscription.allAvailableMarketing` to request marketing consent on every channel the profile has an identifier for.
- **Swift Package Manager support**: The iOS plugin can now be consumed via Swift Package Manager in addition to CocoaPods. ([#101](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/101))
- **Android's `automatic_push_token_forwarding` flag is now three-valued**: the native manifest flag distinguishes leaving it unset (this plugin's existing automatic behavior, unchanged) from explicit `true` (additionally fetches the token at `Klaviyo.initialize()`/foreground) or `false` (disables automatic forwarding entirely). This is **non-breaking** — the unset default preserves existing behavior, and managing the token yourself via `setPushToken(...)` or `registerForPushNotifications()` continues to work alongside it. See the [Migration Guide](MIGRATION_GUIDE.md#migrating-to-v030) for details. ([#115](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/115), [#132](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/132))
- **Android automatic push-open tracking now respects the native opt-out/opt-in flag**: The plugin's automatic "Opened Push" reporting to Klaviyo now respects the native `com.klaviyo.push.automatic_push_open_tracking` manifest `meta-data` key — set it to `false` to disable it (useful if you need to withhold push data until a profile is identified), or `true` to hand reporting to the native SDK's own trampoline mechanism instead (this plugin steps aside to avoid a duplicate call). This does not affect the Dart `push_notification_opened` stream, which never reaches Klaviyo's backend. This is **non-breaking** — the default is unchanged. The `MainActivity.kt` manual `Klaviyo.handlePush()` setup step some integrations carried over is no longer necessary (and now bypasses this opt-out/opt-in if kept) — see the [README](README.md#android-setup).
- **iOS automatic push token forwarding can now be disabled**: The plugin's own APNs token forwarding now respects the native `klaviyo_automatic_push_token_forwarding` `Info.plist` key — set it to `false` to disable forwarding entirely (useful if you need to withhold push data until a profile is identified), or `true` to hand forwarding to the native SDK's own app-delegate swizzler instead. Unset behaves exactly as before. This is **non-breaking** — the default is unchanged. See the [Migration Guide](MIGRATION_GUIDE.md#disabling-automatic-token-forwarding) for details.
- **Android plugin now compiles against Flutter's `compileSdkVersion`**: The Android plugin module tracks `flutter.compileSdkVersion` instead of a hardcoded API 33, so it compiles against whichever SDK level your Flutter version vends (35 on Flutter 3.27–3.34, 36 from 3.35 on). This clears `CheckAarMetadata` failures for apps on AGP 8.13+, where transitive androidx dependencies of the native Android SDK (notably `androidx.webkit`) declare `minCompileSdk=34`. `minSdkVersion` is unchanged at 23, and the plugin still declares no `targetSdk` — your app's Play Store target level is unaffected. ([#127](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/127))
- **Minimum Flutter raised to 3.27.0**: Required by the change above — Flutter only exposes the `flutter` extension to plugin projects from 3.27.0 onward. Apps on Flutter 3.24.x–3.26.x should upgrade Flutter before adopting 0.3.0.
- **Native SDK upgrade**: Now consuming `KlaviyoSwift ~> 5.4.0` and `klaviyo-android-sdk 4.5.1`, which adds the non-web `open_url` scheme allowlist (`mailto:`, `tel:`, `sms:`) on Android. See [klaviyo-swift-sdk 5.4.0](https://github.com/klaviyo/klaviyo-swift-sdk/releases/tag/5.4.0) and [klaviyo-android-sdk 4.5.1](https://github.com/klaviyo/klaviyo-android-sdk/releases/tag/4.5.1) for full native release notes.
- **Silent push support (Android)** — Klaviyo silent pushes are now forwarded to the `onPushNotification` stream on Android as `silent_push_received`, mirroring the existing iOS `handleSilentPush` path. Events fire for every Klaviyo silent push, with or without `key_value_pairs`, and carry the full data payload, with JSON object values (`key_value_pairs`, `_k`) decoded to `Map`s so the payload has the same shape on both platforms. Delivery requires a live Flutter engine: foreground and backgrounded apps both receive events, a terminated one does not, and nothing is persisted or replayed on a later launch — matching both native SDKs. See [Silent Push](README.md#silent-push) for the terminated-state workarounds. ([#87](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/87))
- **SDK logging toggle**: New `setLoggingEnabled(bool)` / `isLoggingEnabled()` APIs silence or resume all Klaviyo SDK logging (native and Dart-side) at runtime. `setLoggingEnabled` can be called before `initialize()` to suppress startup logs. On iOS this bridges to the native `KlaviyoSDK().setLoggingEnabled(_:)` (does not affect `KlaviyoSwiftExtension`); on Android it maps to the native SDK log level (`None` when disabled, restoring the prior level when re-enabled). ([#111](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/111))

### Bug Fixes

- **Silent pushes never reached Dart on Android when the native SDK's push service won the FCM intent** — Android delivers `com.google.firebase.MESSAGING_EVENT` to exactly one service, and the native SDK registers `KlaviyoPushService` for it alongside the plugin's `KlaviyoFlutterPushService`. When the base class won, the subclass never ran: standard push, display and open tracking kept working, but silent pushes were silently dropped. The plugin now removes the base declaration from the merged manifest via `tools:node="remove"`; the subclass extends it and calls `super.onMessageReceived`, so no native behavior is lost. ([#126](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/126))
- **Silent pushes were lost when the host registered a `firebase_messaging` background handler** — `FirebaseMessaging.onBackgroundMessage()` creates a second `FlutterEngine` for the background isolate at registration time. That engine auto-registers its own plugin instance, which never subscribes to the event channel, and it claimed the process-wide reference used to deliver silent pushes — stranding them even while the app was in the foreground. Delivery now belongs to whichever engine has a live Dart listener. ([#126](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/126))

### Platform Support

- **iOS**: Minimum deployment target 13.0, wraps [Klaviyo Swift SDK](https://github.com/klaviyo/klaviyo-swift-sdk) ~> 5.4.0
- **Android**: Minimum SDK version 23, wraps [Klaviyo Android SDK](https://github.com/klaviyo/klaviyo-android-sdk) 4.5.1
- **Flutter**: Minimum Flutter 3.27.0, Dart 3.0.0+

[Full Changelog](https://github.com/klaviyo/klaviyo-flutter-sdk/compare/0.2.0...0.3.0)

## 0.2.0 - 2026-05-04

### What's New

- **Form lifecycle events** — New `onFormLifecycleEvent` stream emits typed `FormShown`, `FormDismissed`, and `FormCtaClicked` events for in-app forms. Use Dart pattern matching for exhaustive handling. ([#75](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/75))
- **Native SDK upgrade** — Now consuming `KlaviyoSwift ~> 5.3.1` and `klaviyo-android-sdk 4.4.0`, which brings:
  - Push notification **action buttons** (up to 3 tappable buttons per Klaviyo push, configured in the Klaviyo dashboard — no integration changes required)
  - **Floating** (Android) / **Flyout** (iOS) in-app form presentation styles
  - Cross-platform form lifecycle hooks (surfaced through `onFormLifecycleEvent` above)

  See [klaviyo-android-sdk 4.4.0](https://github.com/klaviyo/klaviyo-android-sdk/releases/tag/4.4.0) and [klaviyo-swift-sdk 5.3.0](https://github.com/klaviyo/klaviyo-swift-sdk/releases/tag/5.3.0) for full native release notes. ([#88](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/88))

### Bug Fixes

- **Android push tap events** — `onPushNotification` now correctly emits `push_notification_opened` when a user taps a Klaviyo push. Previously the event was silently dropped on Android due to a `com.klaviyo.` namespace prefix mismatch in the intent extras. ([#83](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/83))
- **Re-initialization** — `KlaviyoSDK().initialize()` no longer silently swallows subsequent calls with a different API key, enabling runtime account switching for multi-tenant apps. ([#80](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/80))
- **Flutter version compatibility** — Relaxed the `meta` dependency constraint from `^1.17.0` to `^1.15.0` so the SDK resolves cleanly against Flutter 3.24.x–3.37.x. ([#82](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/82))

### Documentation

- README updated to cover push action buttons, floating/flyout form layouts, and the typed `onFormLifecycleEvent` API. ([#90](https://github.com/klaviyo/klaviyo-flutter-sdk/pull/90))

### Platform Support

- **iOS**: Minimum deployment target 13.0, wraps [Klaviyo Swift SDK](https://github.com/klaviyo/klaviyo-swift-sdk) ~> 5.3.1
- **Android**: Minimum SDK version 23, wraps [Klaviyo Android SDK](https://github.com/klaviyo/klaviyo-android-sdk) 4.4.0
- **Flutter**: Minimum Flutter 3.24.0, Dart 3.0.0+

[Full Changelog](https://github.com/klaviyo/klaviyo-flutter-sdk/compare/0.1.0...0.2.0)


## 0.1.0-alpha.1

Initial alpha release of the Klaviyo Flutter SDK.

### Features

- **SDK Initialization**: Initialize with your Klaviyo public API key
- **Profile Management**: Set and get profile identifiers (email, phone number, external ID), set full profiles with custom properties and location, and reset profiles on logout
- **Event Tracking**: Track custom events with properties and timestamps via `createEvent`
- **Push Notifications**:
  - Register for push notifications (APNs on iOS, FCM on Android)
  - Automatic push token capture and forwarding to Klaviyo
  - Push notification open tracking
  - Silent push support (iOS)
  - Rich push support (images in notifications)
  - Badge count management (iOS)
  - Stream-based push event listener (`onPushNotification`)
- **In-App Forms**: Register/unregister for in-app forms with optional configuration, with stream-based form event listener (`onFormEvent`). Forms module can be excluded to reduce SDK size.
- **Geofencing**: Register/unregister for geofence monitoring. Location module is opt-in to avoid unnecessary dependency on location services.
- **Deep Linking**: Handle Klaviyo universal tracking links with `handleUniversalTrackingLink` for click tracking and link resolution
- **Logging**: Configurable log levels (none, error, warning, info, debug)

### Platform Support

- **iOS**: Minimum deployment target 13.0, wraps [Klaviyo Swift SDK](https://github.com/klaviyo/klaviyo-swift-sdk) ~> 5.2.2
- **Android**: Minimum SDK version 23, wraps [Klaviyo Android SDK](https://github.com/klaviyo/klaviyo-android-sdk) 4.3.1
- **Flutter**: Minimum Flutter 3.24.0, Dart 3.0.0+
