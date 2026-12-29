# Flutter SDK Migration Guide

This guide outlines how developers can migrate from older versions of the
`klaviyo_flutter_sdk` package to newer ones.

> Migrating from the community [`klaviyo_flutter`](https://pub.dev/packages/klaviyo_flutter)
> package to the official SDK? See [MIGRATION.md](./MIGRATION.md) instead.

## Migrating to v1.0.0

### iOS 15.0 is the minimum deployment target

The plugin now requires iOS 15.0 or later; 0.x declared 13.0. Builds fail if your app targets anything lower, so set the iOS deployment target to 15.0 or higher:

- **Xcode**: in `ios/Runner.xcodeproj`, set **iOS Deployment Target** to 15.0 for every target, including any notification service extension.
- **CocoaPods**: if your `ios/Podfile` has a `platform :ios` line, change it to `platform :ios, '15.0'` and run `pod install`.

iOS 15 supports the same devices as iOS 13 (iPhone 6s and newer), so this doesn't drop any devices. Flutter itself requires iOS 15 as of 3.47.

### API removals

1.0 removes APIs deprecated in 0.6.0 and additional APIs listed below. Fix the 0.6.0 deprecation warnings, then work through the table.

| Removed | Replacement |
|---|---|
| `KlaviyoSDK().handlePushNotificationReceived(...)` | Delete the call. Push tracking is automatic. |
| `KlaviyoSDK().handlePushNotificationOpened(...)` | Delete the call. Push opens are tracked automatically and arrive on `onPushOpened`. |
| The `Klaviyo` class (`Klaviyo.instance`) | `KlaviyoSDK()`. [MIGRATION.md](./MIGRATION.md#quick-reference) maps every method. |
| `KlaviyoSDK().onFormEvent` | `KlaviyoSDK().onFormLifecycleEvent`, which emits typed `FormLifecycleEvent`s instead of raw maps. |
| `KlaviyoSDK().dispose()` | Delete the call. If you used it to stop supplying tokens for personalized forms, call `await KlaviyoSDK().unregisterAuthTokenProvider()`. To cancel your own listeners, cancel their `StreamSubscription`s. |
| `KlaviyoNativeWrapper` (including its `dispose()` and `track()`) | `KlaviyoSDK()`. The class is internal and no longer exported. Use `createEvent(KlaviyoEvent.custom(...))` in place of `track()`. |
| `KlaviyoSDK().setLogLevel(...)` and the `KlaviyoLogLevel` enum | `KlaviyoSDK().setLoggingEnabled(bool)` turns native and Dart logging on or off. For native verbosity on Android, set the `com.klaviyo.core.log_level` manifest meta-data (see the README's Android troubleshooting). |
| `KlaviyoSDK().onPushNotification`, `push_token_received` and `push_token_error` events | `KlaviyoSDK().onPushToken`. Each `KlaviyoPushToken` contains a token string and its APNs or FCM type. Registration failures arrive through `onError` as a `KlaviyoException` with code `PUSH_TOKEN_ERROR`. |
| `KlaviyoSDK().onPushNotification`, `push_notification_opened` events | `KlaviyoSDK().onPushOpened`, which emits a `KlaviyoPushOpened` with the push `payload`. |
| `KlaviyoSDK().onPushNotification`, `silent_push_received` events | `KlaviyoSDK().onPushData` in the foreground. Use `KlaviyoSDK.onBackgroundPushData` for background delivery. Both receive `KlaviyoPushData`. |
| `KlaviyoSDK().onPushAction` | `KlaviyoSDK().onPushOpened`. The action is on the same event, so a tap emits one event instead of two. |
| `KlaviyoPushAction` | `KlaviyoPushOpened`, which says what was tapped in `tap`. |
| `OpenWebUrl` (`url`) | `KlaviyoPushOpened.webUrl`. It's set when `tap == KlaviyoPushTap.webUrl`, and for an `open_url` action button, where `tap == KlaviyoPushTap.actionButton`. |
| `ActionButtonTapped` (`buttonId`, `label`, `action`, `url`) | `KlaviyoPushOpened.button`, set when `tap == KlaviyoPushTap.actionButton`. Read `id`, `label`, `action` (a `KlaviyoPushButtonAction`) and `url`. For an `open_url` button, `webUrl` is also set. |
| `KlaviyoNotInitializedException`, `KlaviyoInvalidApiKeyException`, `KlaviyoNetworkException`, `KlaviyoProfileException`, `KlaviyoEventException`, `KlaviyoPushException`, `KlaviyoFormException`, `KlaviyoConfigurationException`, `KlaviyoPermissionException` | `KlaviyoException`. Catch `KlaviyoException` and check `code` for errors that provide one. |
| `KlaviyoException.originalError` typed `dynamic` | Same field, now typed `Object?`. Code that called members on it without a check or cast stops compiling. |
| `ClassifiedProviderError`, `classifyAuthTokenProviderError` and `parseAuthTokenRequestedEventId` | None. These were internal helpers for the auth token bridge. The public package now exports only `AuthTokenProvider` from `auth_token.dart`. |
| `InAppFormConfig.copyWith(isInfinite: ...)` | Use `InAppFormConfig.infinite()` for an infinite config. Pass `sessionTimeoutDuration` to `copyWith` for a finite one. A `copyWith()` with no arguments keeps an infinite config infinite. |
| `KlaviyoSDK().apiKey` | None. Keep the key in your own code if you need it after `initialize()`. The native SDKs own that state. |
| `KlaviyoProfile(id: ...)` | `KlaviyoProfile(externalId: ...)` |
| `KlaviyoProfile(address1: ...)` | `KlaviyoProfile(location: KlaviyoLocation(address1: ...))` |
| `KlaviyoProfile(address2: ...)` | `KlaviyoProfile(location: KlaviyoLocation(address2: ...))` |
| `KlaviyoProfile(region: ...)` | `KlaviyoProfile(location: KlaviyoLocation(region: ...))` |
| `KlaviyoProfile(latitude: '42.36')` | `KlaviyoProfile(location: KlaviyoLocation(latitude: 42.36))`. The old parameter took a `String`; `KlaviyoLocation.latitude` is a `double`. |
| `KlaviyoProfile(longitude: '-71.06')` | `KlaviyoProfile(location: KlaviyoLocation(longitude: -71.06))`. The old parameter took a `String`; `KlaviyoLocation.longitude` is a `double`. |

Before and after, for the `KlaviyoProfile` parameters:

```dart
// Before
final profile = KlaviyoProfile(
  id: 'user_123',
  address1: '123 Main St',
  region: 'MA',
  latitude: '42.3601',
  longitude: '-71.0589',
);

// After
final profile = KlaviyoProfile(
  externalId: 'user_123',
  location: const KlaviyoLocation(
    address1: '123 Main St',
    region: 'MA',
    latitude: 42.3601,
    longitude: -71.0589,
  ),
);
```

If your latitude and longitude come in as strings, convert them with `double.tryParse`.

Before and after, for push opens:

```dart
// Before
KlaviyoSDK().onPushNotification.listen((event) {
  if (event['type'] == 'push_notification_opened') {
    handleOpen(event['data']);
  }
});
KlaviyoSDK().onPushAction.listen((action) {
  switch (action) {
    case OpenWebUrl(): logUrl(action.url);
    case ActionButtonTapped(): logButton(action.buttonId);
  }
});

// After
KlaviyoSDK().onPushOpened.listen((opened) {
  handleOpen(opened.payload);
  final url = opened.webUrl;
  if (url != null) {
    handleUrl(url);
  }
  final button = opened.button;
  if (button != null) {
    handleButton(button.id);
  }
});
```

For the form stream:

```dart
// Before
KlaviyoSDK().onFormEvent.listen((event) {
  if (event['type'] == 'form_lifecycle_event') { ... }
});

// After
KlaviyoSDK().onFormLifecycleEvent.listen((event) {
  switch (event) {
    case FormShown(): ...
    case FormDismissed(): ...
    case FormCtaClicked(): ...
  }
});
```

### The Mobile Inbox classes can no longer be extended or implemented

`InboxMessage`, `InboxMessageDelivery`, `InboxMessageState`, `InboxPage`, `InboxFilter`, `InboxAction`, `InboxBadge`, `InboxMedia`, `InboxDestination`, `InboxDestinationType`, `PushContent`, `UnknownContent` and `KlaviyoInboxException` are now `final`. Code that uses `extends` or `implements` on one of them no longer compiles. Construct the class instead, or wrap it in your own type. In tests, build real instances rather than writing a fake that implements the class.

### Swift Package Manager is the recommended iOS install path

This step isn't required for 1.0: CocoaPods installs keep working with Klaviyo's CocoaPods source (see [CocoaPods apps: add Klaviyo's CocoaPods source](#cocoapods-apps-add-klaviyos-cocoapods-source)). That source carries native iOS releases until the May 2027 release. After that, new native iOS fixes ship only through Swift Package Manager (SwiftPM), so plan to move. The steps are in [Migrating to v0.7.0](#migrating-to-v070).

### Swift Package Manager apps: geofencing is now opt-in

Swift Package Manager builds now follow the same `KLAVIYO_INCLUDE_LOCATION` and `KLAVIYO_INCLUDE_FORMS` switches as CocoaPods, with the same defaults. Before 1.0, Swift Package Manager always linked `KlaviyoLocation` and `KlaviyoForms`. CocoaPods apps don't change.

- **Geofencing is off by default.** If your app uses geofencing, set `KLAVIYO_INCLUDE_LOCATION=true` in the environment of every iOS build. If the variable is missing, the build leaves geofencing out without a build warning, and `registerGeofencing()` only logs a warning and does nothing.
- **Forms stay on.** To leave them out, set `KLAVIYO_INCLUDE_FORMS=false`.

Set the variable on the command line (`KLAVIYO_INCLUDE_LOCATION=true flutter build ios`), on your CI job, or with `launchctl setenv` for Xcode and other apps opened from the Dock. Then run `flutter clean` and delete your app's DerivedData folder. If you build from Xcode, run `flutter pub get` after `flutter clean`, which removes files that Xcode needs. See [Enabling Geofencing](README.md#enabling-geofencing) for the full steps.

## Migrating to v0.7.0

### Swift Package Manager is the recommended iOS install path

This step isn't required yet: CocoaPods installs keep working with Klaviyo's CocoaPods source (see [CocoaPods apps: add Klaviyo's CocoaPods source](#cocoapods-apps-add-klaviyos-cocoapods-source)). That source carries native iOS releases until the May 2027 release. After that, new native iOS fixes ship only through Swift Package Manager (SwiftPM), so plan to move:

1. Upgrade to Flutter 3.41 or later. Flutter 3.44 and later use SwiftPM by default; on 3.41–3.43, run `flutter config --enable-swift-package-manager`.
2. Follow Flutter's [Swift Package Manager guide for app developers](https://docs.flutter.dev/packages-and-plugins/swift-package-manager/for-app-developers).
3. If you have a notification service extension, link `KlaviyoSwiftExtension` with SwiftPM, as in the README's [Notification Service Extension (iOS)](README.md#notification-service-extension-ios) steps, and remove its pod.

In 0.7.0, SwiftPM builds always link in-app forms and geofencing, and the `KLAVIYO_INCLUDE_FORMS` / `KLAVIYO_INCLUDE_LOCATION` flags have no effect. From 1.0.0, SwiftPM builds follow both flags, and geofencing is off unless you turn it on. See [Swift Package Manager apps: geofencing is now opt-in](#swift-package-manager-apps-geofencing-is-now-opt-in).

## Migrating to v0.6.0

- `KlaviyoProfile.toJson` now nests custom properties under `properties` instead of merging them into the top level, so code that reads custom keys from its output must read them from `json['properties']`; `KlaviyoProfile.fromJson` still accepts the old flat shape, but ignores unknown top-level keys when a nested `properties` map is present.
- In 0.5.0, a snake_case standard key inside `properties`, such as `first_name` or `email`, set the standard field because `toJson` flattened `properties` into the top level. It still does, on both iOS and Android, and if the matching typed field is also set, the typed field wins. Standard attribute keys are now matched in camelCase too, so `firstName` inside `properties` sets the first name as well; in 0.5.0 it was dropped. Prefer the typed `KlaviyoProfile` fields or `setProfileAttribute` for standard fields, and keep `properties` for custom keys.
- On iOS, `setProfileAttribute('email', …)` and `setProfileProperties({'email': …})` (also `phone_number` and `external_id`) used to create a custom property. They now set the identifier, as on Android, which can switch the tracked profile. Use a different key if you meant a custom property.
- `setProfile`, `setProfileAttribute` and `setProfileProperties` now ignore null values on both platforms. Android already skipped them; iOS used to send them as JSON null. Null doesn't clear a property.

### Silent push is now push data, split into `onPushData` and `onBackgroundPushData`

Push data covers Klaviyo silent pushes and visible pushes that carry key/value pairs. When the
OS delivers a qualifying push, it reaches Dart in one place, chosen by app state when it arrives: the
`onPushData` stream in the foreground, or a handler you register with
`KlaviyoSDK.onBackgroundPushData` in the background or while the app isn't running. Without a
handler, background push data is dropped.

`silent_push_received` on `onPushNotification` still fires for the same foreground pushes, so
existing listeners keep working, but it no longer fires in the background. It now also fires for
visible pushes with key/value pairs.

On iOS, visible pushes with key/value pairs can reach foreground `onPushData` through
`willPresent` without `content-available`. Background delivery on arrival requires Background
Processing on the Klaviyo message so it includes `content-available`. If iOS wakes the app, the
remote-notification callback routes the data to `onBackgroundPushData`, not `onPushData`.
A later tap emits `onPushOpened`. Both iOS data entry paths require a Klaviyo `_k` marker at the
top level or under `body`. Hand-built test payloads need it too. See [iOS delivery rules](README.md#ios).

1. Move background work into a top-level function annotated with `@pragma('vm:entry-point')` and
   register it in `main()` before `runApp`:

   ```dart
   @pragma('vm:entry-point')
   Future<void> onKlaviyoPushData(KlaviyoPushData data) async {
     // Background work. No UI.
   }

   void main() async {
     WidgetsFlutterBinding.ensureInitialized();
     await KlaviyoSDK.onBackgroundPushData(onKlaviyoPushData);
     runApp(const MyApp());
   }
   ```

2. **iOS**: in `AppDelegate.swift`, replace the body of
   `application(_:didReceiveRemoteNotification:fetchCompletionHandler:)` with a single call to
   `KlaviyoFlutterSdkPlugin.shared.handleSilentPush(userInfo:fetchCompletionHandler:)`, passing the
   system completion handler, for every push. Remove your own `aps.alert` check and your own
   `completionHandler` call: the plugin now decides which pushes are push data and calls the
   completion handler for every push. If another provider also handles this callback, branch on its
   payload before the Klaviyo call and complete those pushes yourself. See
   [iOS Setup](README.md#ios-setup). `handleSilentPush(userInfo:)` still compiles but is deprecated. It runs the same routing, so
   a push that arrives in the background is dropped when no `KlaviyoSDK.onBackgroundPushData` handler
   is registered, even if a stream listener is attached.

   If your `userNotificationCenter(_:willPresent:withCompletionHandler:)` override does not call
   `super`, add this call to that override:

   ```swift
   KlaviyoFlutterSdkPlugin.shared.handleWillPresent(notification)
   ```

   Keep your existing presentation options and completion-handler call in `willPresent`. This
   helper only observes the notification. With no override, or an override that calls `super`,
   the plugin observes `willPresent` automatically.

   Until you update the remote-notification snippet, its `aps.alert` check still filters out
   visible pushes with key/value pairs from that callback.

3. **Android**: no setup change. If you used `firebase_messaging`'s `onBackgroundMessage` only to
   catch Klaviyo silent pushes while the app was killed, you can remove it. If you keep it, see
   [Push Data > Android](README.md#android) before skipping Klaviyo pushes there: that is only safe
   once your merged manifest routes `MESSAGING_EVENT` to `KlaviyoFlutterPushService`.

### CocoaPods apps: add Klaviyo's CocoaPods source

Version 0.6.0 of this plugin needs native iOS SDK 5.7.0. CocoaPods trunk is read-only and stopped at 5.6.0, so trunk cannot supply it. Swift Package Manager apps need no change.

If your app installs through CocoaPods (Flutter 3.27–3.40, or SwiftPM turned off), add these two lines at the top of `ios/Podfile`:

```ruby
source 'https://github.com/klaviyo/klaviyo-swift-sdk.git'
source 'https://cdn.cocoapods.org/'
```

Then, in the `ios` directory, run `pod install`. If your project is already locked to an earlier version, run `pod update` with the Klaviyo pods your app uses instead (`pod update KlaviyoSwift KlaviyoForms`, plus `KlaviyoLocation` if you enabled geofencing). Updating `KlaviyoSwift` alone can leave the app on 5.6.0 with no error, because a locked `KlaviyoForms` or `KlaviyoLocation` holds `KlaviyoCore` at 5.6.0. If you have a notification service extension that uses the `KlaviyoSwiftExtension` pod, it comes from the same source, and `ios/Podfile` should pin it to the plugin's native version (`'5.7.0'`).

Without the lines, `pod install` fails with `None of your spec sources contain a spec satisfying the dependency: KlaviyoSwift`. Flutter follows that with a "specs repository is too out-of-date" hint. `pod repo update` does not help, so add the lines instead.

This CocoaPods source is available until the May 2027 release. After that, new native iOS releases ship only through Swift Package Manager, which needs Flutter 3.41+.

### Deprecated APIs

The following APIs remain available in 0.6.0 and are scheduled for removal in 1.0. Replace calls
before upgrading to 1.0. The push-data routing changes above already apply in 0.6.0.

| Deprecated API | Replacement or action |
|---|---|
| `KlaviyoSDK.onPushNotification` | `onPushToken` for tokens/errors, `onPushOpened` for taps, `onPushData` for foreground data and `onBackgroundPushData` for background work. |
| `KlaviyoSDK.onPushAction` | `onPushOpened`, which carries action-button and web-link tap details. |
| `KlaviyoPushAction` | `KlaviyoPushOpened` from `onPushOpened`. |
| `OpenWebUrl` | `KlaviyoPushOpened` with `tap == KlaviyoPushTap.webUrl`; read `webUrl`. |
| `ActionButtonTapped` | `KlaviyoPushOpened` with `tap == KlaviyoPushTap.actionButton`; read `button`. |
| `KlaviyoSDK.onFormEvent` | `onFormLifecycleEvent`, which emits typed `FormLifecycleEvent`s. |
| `KlaviyoSDK.handlePushNotificationReceived` | Remove the Dart call; push tracking is automatic. Keep the required native forwarding. |
| `KlaviyoSDK.handlePushNotificationOpened` | Remove the Dart call; push tracking is automatic. Keep the required native forwarding. |
| `KlaviyoNativeWrapper` | Call the public `KlaviyoSDK` API; the wrapper becomes internal in 1.0. |
| `KlaviyoSDK.dispose()` | Remove it; to turn off personalized forms, explicitly `await KlaviyoSDK().unregisterAuthTokenProvider()` instead. Event streams now stay open. |
| `KlaviyoNativeWrapper.dispose()` | Remove it; it is now a no-op. |
| `KlaviyoSDK.setLogLevel(...)` | `setLoggingEnabled(bool)` for Dart/native logging on or off. |
| `KlaviyoLogLevel` | Remove the enum use when replacing `setLogLevel` with `setLoggingEnabled(bool)`. |
| `Klaviyo.instance.isKlaviyoPush(data)` (community compatibility shim) | Use `data.isKlaviyoNotification` for raw messages from another library; remove the check only if it solely gated the old `handlePush` call. |

`isKlaviyoNotification` remains supported for raw-message detection and is not deprecated. For
Klaviyo-only delivery, prefer the [typed push streams](README.md#typed-push-streams) and registered
background handler. Buffered push opens/actions reach the first subscriber of each stream once;
use `getInitialPushNotification()` to reread the launch tap. Other community-package shims are
covered in [MIGRATION.md](MIGRATION.md).

## Migrating to v0.3.0

### Android's `automatic_push_token_forwarding` flag is now three-valued

The native Android SDK's `com.klaviyo.push.automatic_push_token_forwarding` manifest flag has three
states, because leaving it unset is different from setting it to `false`:

| Value | Behavior |
|---|---|
| **not set** (default) | `KlaviyoFlutterPushService` forwards a token whenever FCM delivers one — this plugin's existing automatic behavior, unchanged. This plugin initializes Klaviyo from Dart after `Application.onCreate`, so a token FCM delivers before that call is silently dropped. |
| **`true`** | Additionally fetches and registers the current token at `Klaviyo.initialize()` and on each foreground. |
| **`false`** | Disables automatic forwarding entirely. |

**No action is required on Android** — the unset default preserves this plugin's existing
automatic-forwarding behavior. Manual token management via `setPushToken(...)` continues to work
alongside it at no cost — the native SDK only sends a request when the push state actually changes.

**iOS default behavior is unchanged, and was already automatic.** This plugin registers its own
application delegate and forwards the APNs token to Klaviyo whenever iOS delivers one, unless you
explicitly opt out — see [Disabling automatic token forwarding](#disabling-automatic-token-forwarding)
below. If you haven't set `klaviyo_automatic_push_token_forwarding` in your `Info.plist`, there is
nothing to migrate on iOS.

See the [README](https://pub.dev/packages/klaviyo_flutter_sdk) for full token-collection guidance.

### Disabling automatic token forwarding

There is no way to disable automatic token forwarding from Dart, but each platform's native
`automatic_push_token_forwarding` flag now works as a real escape hatch: on iOS, this plugin itself
reads the `Info.plist` key and stands down when it's explicitly set (`true` hands forwarding to the
native SDK's own app-delegate swizzler instead; `false` disables it entirely); on Android, only an
explicit `false` disables it — `true` and unset both keep this plugin's forwarding on, since it runs
through the native SDK's own service either way. See the **Advanced** note under
[Automatic Token Forwarding](./README.md#automatic-token-forwarding) for the exact per-platform
behavior.

> **Looking ahead:** a future release may add a cross-platform way to control automatic push
> integration from Dart, and may align `automatic_push_open_tracking` and
> `automatic_push_token_forwarding` *default* behavior across platforms. If that happens, apps that
> prefer to manage push integration manually would opt out through that API rather than through
> native platform-specific configuration. This is a forward-looking heads-up — nothing changes until
> that release, and we will document the exact steps in its migration guide.
