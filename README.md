# Klaviyo Flutter SDK

A Flutter plugin that wraps the native [Klaviyo iOS](https://github.com/klaviyo/klaviyo-swift-sdk) and [Android](https://github.com/klaviyo/klaviyo-android-sdk) SDKs, enabling you to integrate Klaviyo's marketing automation features into your Flutter apps.

## Table of Contents

- [Features](#features)
- [Requirements](#requirements)
- [Installation](#installation)
- [Initialization](#initialization)
- [Platform Setup](#platform-setup)
  - [iOS](#ios-setup)
  - [Android](#android-setup)
- [Profile Management](#profile-management)
- [Event Tracking](#event-tracking)
- [Subscriptions](#subscriptions)
- [Push Notifications](#push-notifications)
  - [Prerequisites](#prerequisites)
  - [Requesting Permissions](#requesting-notification-permissions)
  - [Token Collection](#token-collection)
  - [Handling Push Opens](#handling-push-notification-opens)
  - [Action Buttons](#action-buttons)
  - [Rich Push](#rich-push)
    - [Notification Service Extension (iOS)](#notification-service-extension-ios)
  - [Badge Count (iOS)](#badge-count-ios-only)
- [In-App Forms](#in-app-forms)
  - [Personalized Forms Authentication](#personalized-forms-authentication)
  - [Previewing Draft Forms on a Device](#previewing-draft-forms-on-a-device)
  - [Monitoring Form Lifecycle Events](#monitoring-form-lifecycle-events)
- [Deep Linking](#deep-linking)
- [Geofencing](#geofencing)
- [Mobile Inbox](#mobile-inbox)
  - [Prerequisites](#prerequisites-2)
  - [Module Configuration](#module-configuration)
  - [Setup](#setup)
  - [Fetching Messages](#fetching-messages)
  - [Updating Message State](#updating-message-state)
  - [Observing Changes](#observing-changes)
  - [Tracking Clicks](#tracking-clicks)
- [Optional Module Configuration](#optional-module-configuration)
  - [Enabling Geofencing](#enabling-geofencing)
  - [Disabling In-App Forms](#disabling-in-app-forms)
- [Profile Reset (Logout)](#profile-reset-logout)
- [SDK Logging](#sdk-logging)
- [API Reference](#api-reference)
- [Troubleshooting](#troubleshooting)
- [Contributing](#contributing)

## Features

- **Profile Management** — Set user profiles, emails, phone numbers, and custom properties
- **Event Tracking** — Track custom events and user interactions
- **Push Notifications** — Register for and handle push notifications with automatic token handling
- **In-App Forms** — Display and manage in-app forms for lead capture
- **Deep Linking** — Handle custom URL schemes, universal links, and Klaviyo tracking links
- **Geofencing** — Observe geofences for location-based event tracking
- **Mobile Inbox** — Read, manage and track clicks on the pushes this device has received

## Requirements

| Platform | Minimum Version |
|----------|----------------|
| Flutter  | 3.41.0+ with Swift Package Manager (recommended); 3.27.0+ with CocoaPods, until the May 2027 release |
| Dart     | 3.x            |
| iOS      | 15.0+          |
| Android `minSdkVersion` | 23+ |
| Android `compileSdkVersion` | 35+ (tracks `flutter.compileSdkVersion`) |
| Android Gradle Plugin (AGP) | 8.6+ (AGP 9 supported, with or without built-in Kotlin) |
| Gradle   | 8.7+           |
| Kotlin Gradle Plugin | 1.8.0+, declared by your app (not needed under AGP 9 built-in Kotlin) |

## Installation

Add `klaviyo_flutter_sdk` to your `pubspec.yaml`:

```yaml
dependencies:
  klaviyo_flutter_sdk: ^0.7.0
```

On iOS, Swift Package Manager (SwiftPM) is the recommended install path. It needs Flutter 3.41 or later. Flutter 3.44 and later use SwiftPM by default. On Flutter 3.41–3.43, turn it on once:

```bash
flutter config --enable-swift-package-manager
```

Apps on Flutter 3.27–3.40, or with SwiftPM turned off, install through CocoaPods (see [iOS Setup](#ios-setup)).

> **CocoaPods is available until the May 2027 release.** CocoaPods trunk is read-only, so native iOS releases after 5.6.0 reach CocoaPods only through Klaviyo's own CocoaPods source (see [iOS Setup](#ios-setup)). That source carries native iOS releases up to and including the May 2027 release. After that, new native iOS fixes ship only through SwiftPM, which needs Flutter 3.41+. To switch now, see Flutter's [Swift Package Manager guide for app developers](https://docs.flutter.dev/packages-and-plugins/swift-package-manager/for-app-developers).

A complete working example is available in the [`example/`](example/) directory.

## Initialization

```dart
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await KlaviyoSDK().initialize(
    apiKey: 'YOUR_KLAVIYO_PUBLIC_API_KEY',
  );

  runApp(MyApp());
}
```

## Platform Setup

The Flutter plugin depends on the native Swift and Android SDKs, which are automatically installed by the plugin. On Android, required permissions are also automatically added via manifest merging.

The sections below cover required native configuration for push notification handling.

### iOS Setup

**1. Build with Swift Package Manager**

With SwiftPM on (see [Installation](#installation)), `flutter build ios` or `flutter run` resolves the plugin and the native Klaviyo SDK. You don't need `pod install`.

Under SwiftPM the plugin always links `KlaviyoSwift`, `KlaviyoForms` and `KlaviyoLocation`. In-app forms and geofencing are always available, and the `KLAVIYO_INCLUDE_FORMS` / `KLAVIYO_INCLUDE_LOCATION` Podfile flags have no effect. Geofencing still needs the `Info.plist` entries in [Enabling Geofencing](#enabling-geofencing) before you call `registerGeofencing()`. Mobile Inbox is the exception: it is linked only when `KLAVIYO_INCLUDE_INBOX=true` is set for the build (see [Mobile Inbox](#mobile-inbox)).

**CocoaPods:** with SwiftPM off, add Klaviyo's CocoaPods source to the top of `ios/Podfile`, then install the pods. CocoaPods trunk is read-only, so native iOS releases after 5.6.0 are served from the `klaviyo-swift-sdk` repository instead, until the May 2027 release:

```ruby
source 'https://github.com/klaviyo/klaviyo-swift-sdk.git'
source 'https://cdn.cocoapods.org/'
```

Keep both lines. Declaring a `source` turns off CocoaPods' default trunk source, so the second line keeps it for your other pods.

```bash
cd ios && pod install
```

If `pod install` fails with `None of your spec sources contain a spec satisfying the dependency: KlaviyoSwift`, the source lines are missing. Flutter then prints "CocoaPods's specs repository is too out-of-date", but `pod repo update` does not fix it. Add the two lines.

**2. Enable Capabilities**

Open your project in Xcode (`ios/Runner.xcworkspace`), select the **Runner** target, go to **Signing & Capabilities**, and add:
- **Push Notifications** (Required for APNs push notifications)
- **Background Modes** → check **Remote notifications** (Required for push data: silent pushes and pushes with key/value pairs)

**3. AppDelegate Setup**

To display push notifications in the foreground and track "Open" events, update your `ios/Runner/AppDelegate.swift`:

1. Import the plugin module: `import klaviyo_flutter_sdk`
2. Set the notification delegate: Assign `UNUserNotificationCenter.current().delegate = self` in `application(_:didFinishLaunchingWithOptions:)`
3. Implement (or update) the `userNotificationCenter` methods to forward events to the Klaviyo SDK (see example code below)

> **Note on Push Token Handling:** The plugin automatically intercepts `didRegisterForRemoteNotificationsWithDeviceToken` to capture the APNs token. If you override this method (e.g., for another push provider), call `super`:
>
> ```swift
> override func application(
>     _ application: UIApplication,
>     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
> ) {
>     super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
>     // Your custom token handling here
> }
> ```

**Full AppDelegate example:**

```swift
import UIKit
import Flutter
import klaviyo_flutter_sdk

@main
@objc class AppDelegate: FlutterAppDelegate {

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self

        // ... Your existing setup code ...

        GeneratedPluginRegistrant.register(with: self)
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    // Handle foreground notifications
    override func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // If your willPresent override doesn't call super, add this line.
        // The plugin receives willPresent automatically when it does.
        KlaviyoFlutterSdkPlugin.shared.handleWillPresent(notification)

        // Show banner, sound, and badge even when the app is open
        completionHandler([.banner, .sound, .badge])

        // ... Your custom logic (if any) ...
    }

    // Forward tap events to Klaviyo
    override func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // Forward the "Open" event to the Klaviyo SDK
        KlaviyoFlutterSdkPlugin.shared.handleNotificationResponse(response)

        // ... Your custom logic (if any) ...

        // Complete the system callback
        completionHandler()
    }

    // Forward push data to Klaviyo (required for onPushData / onBackgroundPushData)
    override func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        // Forward every push. The plugin delivers silent pushes and pushes with
        // key/value pairs to Dart, and calls completionHandler for every push:
        // right away for pushes it skips or receives in the foreground, and once
        // your Dart background handler finishes (or after 25 seconds) otherwise.
        // If another provider also handles this callback, branch on its payload
        // before this call and call completionHandler yourself for those pushes.
        KlaviyoFlutterSdkPlugin.shared.handleSilentPush(
            userInfo: userInfo,
            fetchCompletionHandler: completionHandler
        )
    }
}
```

> **Note on automatic tracking:** Keep the manual `AppDelegate` wiring shown above. The native iOS SDK offers an opt-in automatic push-open tracking mode (`klaviyo_automatic_push_open_tracking` in `Info.plist`), but it does **not** replace this wiring in a Flutter app: the Dart `push_notification_opened` stream is emitted by the plugin, which only learns about the tap through the `userNotificationCenter(_:didReceive:...)` code above. Enabling the flag is safe rather than harmful — the native SDK still tracks the "Opened Push" event and resolves the notification's deep link/web URL — but it is redundant here, since the plugin's own Dart-facing events still depend on the manual wiring. See the native [iOS docs](https://github.com/klaviyo/klaviyo-swift-sdk#tracking-open-events) for that behavior.

### Android Setup

**1. Push Notification Opens (automatic)**

No `MainActivity.kt` changes are required. The plugin tracks push notification opens on its own via
Flutter's Activity lifecycle hooks, on cold and warm starts. It reports the "Opened Push" event to
Klaviyo and emits the Dart `push_notification_opened` stream. On a cold start the event is held until
your Dart listener subscribes — see
[Handling Push Notification Opens](#handling-push-notification-opens). If an earlier version of this
SDK had you add a manual `Klaviyo.handlePush(intent)` call in `MainActivity.kt`, you can remove it —
the plugin's automatic handling already covers it.

> **Native tracking and the `com.klaviyo.push.automatic_push_open_tracking` manifest `meta-data`
> key:**
>
> | Value | Behavior |
> | --- | --- |
> | unset (default) | This plugin reports "Opened Push" to Klaviyo itself |
> | `true` | The native SDK's own trampoline mechanism reports it instead — this plugin steps aside to avoid a duplicate call |
> | `false` | Disabled entirely — no "Opened Push" reporting, useful if you need to withhold push data until a profile is identified |
>
> None of this affects the Dart stream above, which never reaches Klaviyo's backend. **A manual
> `Klaviyo.handlePush()` call of your own bypasses this flag entirely** — remove any such call (per
> the note above) if you rely on either the `true` or `false` behavior.
>
> **Looking ahead:** a future major version may remove this plugin's own native-tracking call
> entirely and rely solely on the native SDK's trampoline mechanism, so `true` becomes the only
> behavior — the Dart `push_notification_opened` stream above would be unaffected.
>
> iOS has a separate opt-in flag for the equivalent native behavior — see the
> [Note on automatic tracking](#ios-setup) under iOS Setup.

**2. KlaviyoPushService Declaration**

The plugin auto-registers `KlaviyoFlutterPushService` (a subclass of `KlaviyoPushService`) for `com.google.firebase.MESSAGING_EVENT`. The subclass invokes `super.onMessageReceived(message)` so all standard Klaviyo push handling still runs, and additionally routes Klaviyo push data to Dart (see [Push Data](#push-data)). **No host-app manifest changes are required** unless your app also uses `firebase_messaging` or another FCM library — if it does, see [Using with firebase_messaging (or another FCM library)](#using-with-firebase_messaging-or-another-fcm-library).

Android delivers `MESSAGING_EVENT` to exactly one service, so the plugin also removes the native SDK's own `KlaviyoPushService` from the merged manifest via `tools:node="remove"`. Without that, the base class can win the intent and the subclass never runs — standard push keeps working, but push data never reaches Dart. Nothing is lost by removing it, since `KlaviyoFlutterPushService` extends it and calls `super`.

> **Migrating from earlier versions**: if your app previously declared `<service android:name="com.klaviyo.pushFcm.KlaviyoPushService">` for `MESSAGING_EVENT`, **remove it**. A declaration in your own manifest takes priority over everything the plugin contributes, so it would win the intent and suppress push data forwarding. If you need custom FCM handling, subclass `KlaviyoFlutterPushService` rather than registering a second service. If your app also uses another FCM library, see [Using with firebase_messaging (or another FCM library)](#using-with-firebase_messaging-or-another-fcm-library).

#### Using with firebase_messaging (or another FCM library)

FCM delivers each `MESSAGING_EVENT` to exactly one service. `firebase_messaging` registers its own, and it wins over this plugin's, so Klaviyo pushes never display, push data never reaches Dart, and no error is logged.

Declare `KlaviyoFlutterPushService` in your app's `android/app/src/main/AndroidManifest.xml`, inside `<application>`. Your app's manifest is merged ahead of every library manifest, so this declaration is the one FCM picks:

```xml
<service
    android:name="com.klaviyo.klaviyo_flutter_sdk.KlaviyoFlutterPushService"
    android:exported="false">
    <intent-filter>
        <action android:name="com.google.firebase.MESSAGING_EVENT" />
    </intent-filter>
</service>
```

If you subclass `KlaviyoFlutterPushService`, put your class name in `android:name` and call `super.onMessageReceived(message)` in any override. A subclass needs `firebase-messaging` on your app's compile classpath, in `android/app/build.gradle.kts`:

```kotlin
implementation(platform("com.google.firebase:firebase-bom:<version>"))
implementation("com.google.firebase:firebase-messaging")
```

See the [Android SDK's Advanced Setup](https://github.com/klaviyo/klaviyo-android-sdk#advanced-setup) for subclassing and custom handling.

`firebase_messaging` still receives messages through its own broadcast receiver, so `onMessage` and `onBackgroundMessage` keep firing. `onTokenRefresh` stops firing on Android. Use `KlaviyoSDK().onPushToken` instead: it emits a `KlaviyoPushToken` with type `KlaviyoPushTokenType.fcm` when FCM rotates the token. It emits even when `com.klaviyo.push.automatic_push_token_forwarding` is `false`. If you override `onNewToken` in a subclass, call `super.onNewToken(token)` to keep both Dart delivery and native forwarding.

## Profile Management

```dart
// Set a complete profile
final profile = KlaviyoProfile(
  email: 'user@test.com',
  firstName: 'John',
  lastName: 'Doe',
  phoneNumber: '+2125557890',
  properties: {
    'plan': 'premium',
    'signup_date': DateTime.now().toIso8601String(),
  },
);
await KlaviyoSDK().setProfile(profile);
```

```dart
// Set individual properties
await KlaviyoSDK().setEmail('user@example.com');
await KlaviyoSDK().setPhoneNumber('+1234567890');
await KlaviyoSDK().setExternalId('user123');
await KlaviyoSDK().setProfileProperties({
  'preferences': {'notifications': true},
});
await KlaviyoSDK().setProfileAttribute(ProfileProperty.firstName, 'John');
```

### Standard Profile Attributes

Use the `ProfileProperty` constants as keys for `setProfileAttribute` and `setProfileProperties`:

```dart
await KlaviyoSDK().setProfileAttribute(ProfileProperty.firstName, 'Jane');
await KlaviyoSDK().setProfileProperties({
  ProfileProperty.city: 'Boston',
  ProfileProperty.zip: '02110',
  'favorite_color': 'blue', // custom property
});
```

Raw strings still work. Matching ignores case and accepts camelCase or snake_case, so `ProfileProperty.firstName`, `'first_name'`, `'firstName'` and `'FIRST_NAME'` all set the first name. Any other key is stored as a custom property under the key you passed.

| Standard field | Constant | Accepted string keys |
|----------------|----------|----------------------|
| First name | `ProfileProperty.firstName` | `first_name`, `firstName` |
| Last name | `ProfileProperty.lastName` | `last_name`, `lastName` |
| Organization | `ProfileProperty.organization` | `organization` |
| Title | `ProfileProperty.title` | `title` |
| Image URL | `ProfileProperty.image` | `image` |
| Address line 1 | `ProfileProperty.address1` | `address1`, `address_1` |
| Address line 2 | `ProfileProperty.address2` | `address2`, `address_2` |
| City | `ProfileProperty.city` | `city` |
| Country | `ProfileProperty.country` | `country` |
| Region | `ProfileProperty.region` | `region` |
| Zip | `ProfileProperty.zip` | `zip` |
| Latitude | `ProfileProperty.latitude` | `latitude` |
| Longitude | `ProfileProperty.longitude` | `longitude` |
| Timezone | `ProfileProperty.timezone` | `timezone`, `timeZone`, `time_zone` |

The identifier keys `email`, `phone_number` and `external_id` (matched exactly) set the profile's identifiers, the same as `setEmail`, `setPhoneNumber` and `setExternalId`. Number and bool values for standard text fields are sent as strings, and latitude and longitude accept numbers or numeric strings; a value that can't be converted is dropped with a warning. Null values are ignored and don't clear a property.

## Event Tracking

```dart
// Track a predefined event
final openedAppEvent = KlaviyoEvent(
  name: EventMetric.openedApp,
  properties: {
    'source': 'home_screen',
  },
);
await KlaviyoSDK().createEvent(openedAppEvent);
```

```dart
// Track a custom event
final customEvent = KlaviyoEvent.custom(
  metric: 'User Completed Tutorial',
  properties: {
    'tutorial_id': 'intro_v2',
    'completion_time_seconds': 245,
  },
);
await KlaviyoSDK().createEvent(customEvent);
```

```dart
// Track a purchase event with value
final purchaseEvent = KlaviyoEvent.custom(
  metric: 'Purchase Completed',
  properties: {
    'currency': 'USD',
    'product_id': 'prod_123',
    'product_name': 'Premium Subscription',
  },
  value: 99.99,
);
await KlaviyoSDK().createEvent(purchaseEvent);
```

Set `valueCurrency` to an ISO 4217 code (e.g. `EUR`) to say which currency `value` is in. Klaviyo rejects an event whose code is not valid ISO 4217.

```dart
// Track a purchase event with value and currency
final euroPurchaseEvent = KlaviyoEvent.custom(
  metric: 'Purchase Completed',
  value: 10.0,
  valueCurrency: 'EUR',
);
await KlaviyoSDK().createEvent(euroPurchaseEvent);
```

## Subscriptions

Subscribe the current profile to a Klaviyo list and record its consent. Set the profile's email
and/or phone number **before** subscribing — a request whose channel has no matching identifier on
the profile is dropped with a warning from the native SDK.

Push subscriptions are not created through this API. See [Push Notifications](#push-notifications).

```dart
// Request specific consent per channel
await KlaviyoSDK().createSubscription(
  KlaviyoSubscription(
    listId: 'ABC123',
    channels: const KlaviyoSubscriptionChannels(
      email: {EmailConsent.marketing, EmailConsent.openTracking},
      sms: {MessagingConsent.marketing},
    ),
  ),
);
```

```dart
// Attach a signup source label, stored as the consent record's $source
await KlaviyoSDK().createSubscription(
  KlaviyoSubscription(
    listId: 'ABC123',
    channels: const KlaviyoSubscriptionChannels(
      sms: {MessagingConsent.marketing},
      whatsapp: {MessagingConsent.transactional},
    ),
    customSource: 'Checkout screen',
  ),
);
```

```dart
// Request marketing consent on every channel the profile has an identifier for
await KlaviyoSDK().createSubscription(
  KlaviyoSubscription.allAvailableMarketing(listId: 'ABC123'),
);
```

Each channel accepts only the consent types the API supports for it: email takes `marketing` and
`openTracking`, while SMS and WhatsApp take `marketing` and `transactional`. Omitting a channel
leaves it untouched.

## Push Notifications

### Prerequisites

**Platform-specific setup:**
- Complete the [iOS Setup](#ios-setup) and [Android Setup](#android-setup) sections above
- For additional context, see the native push documentation: [Android](https://github.com/klaviyo/klaviyo-android-sdk#push-notifications) | [iOS](https://github.com/klaviyo/klaviyo-swift-sdk#push-notifications)

**Key requirements:**
- Firebase project configured (for both platforms)
- `google-services.json` (Android) and `GoogleService-Info.plist` (iOS) added to your project
- Push notifications configured in your [Klaviyo account settings](https://help.klaviyo.com/hc/en-us/articles/14750928993307)

### Requesting Notification Permissions

Permission can be managed from Flutter code or platform-specific native code. Either approach informs the Klaviyo SDK of the permission change. For Flutter-side handling, use a third-party package such as [firebase_messaging](https://pub.dev/packages/firebase_messaging) or [permission_handler](https://pub.dev/packages/permission_handler).

### Token Collection

The Klaviyo SDK needs to register the device's push token. Choose one of the following approaches:

#### Automatic Token Forwarding

**This plugin forwards the push token to Klaviyo automatically by default on both platforms.** No
native code is required in your app to make token registration work:

- **Android** — the plugin auto-registers `KlaviyoFlutterPushService` (a `FirebaseMessagingService`,
  subclassing the native SDK's `KlaviyoPushService`) via manifest merge, which forwards the FCM
  token to Klaviyo.
- **iOS** — this plugin registers itself as an application delegate and intercepts
  `didRegisterForRemoteNotificationsWithDeviceToken`. By default it forwards the token to Klaviyo
  itself; see the **Advanced** note below for how `klaviyo_automatic_push_token_forwarding` changes
  this. If you override that method in your own `AppDelegate`, call `super` — otherwise neither this
  forwarding nor the Dart `push_token_received` event will fire, regardless of that flag's value,
  since both live in the same delegate callback — see [iOS Setup](#ios-setup).

On iOS the token is only delivered once your app registers for remote notifications — via
`registerForPushNotifications()` (Option B) or a package such as `firebase_messaging` (Option A).

Manual token management (Option A) remains the recommended baseline: it works identically on both
platforms and gives you control over the token pipeline, such as forwarding the token to multiple push
providers. Setting the token yourself alongside automatic forwarding is expected and needs no
coordination — the native SDK only sends a request when the push state actually changes, so a
redundant registration costs nothing.

<details>
<summary><strong>Advanced:</strong> native SDK configuration flags</summary>

Both native SDKs expose an `automatic_push_token_forwarding` flag. Most Flutter apps should not set
either one.

- **iOS** — the `klaviyo_automatic_push_token_forwarding` `Info.plist` key now also gates this
  plugin's own forwarding: leave it unset for today's default (this plugin forwards), set it to
  `true` to let the native SDK's app-delegate swizzler own forwarding instead (this plugin steps
  aside to avoid a duplicate call), or set it to `false` to disable forwarding entirely.
- **Android** — the `com.klaviyo.push.automatic_push_token_forwarding` manifest `meta-data` key is
  three-valued, because leaving it unset is different from setting it to `false`:

  | Value | Behavior |
  |---|---|
  | **not set** (default) | `KlaviyoFlutterPushService` forwards a token whenever FCM delivers one — this plugin's existing automatic behavior, unaffected. This plugin initializes Klaviyo from Dart after `Application.onCreate`, so a token FCM delivers before that call is silently dropped. |
  | **`true`** | Additionally fetches and registers the current token at `Klaviyo.initialize()` and on each foreground. |
  | **`false`** | Disables forwarding entirely — set this only if you register the token yourself, since Klaviyo otherwise keeps whatever token it last stored, which goes stale once FCM rotates it. |

  This flag controls only native forwarding. Dart still receives FCM tokens through `onPushToken`, including rotations. If you set the flag to `false`, pass `event.token` from the `KlaviyoPushToken` event to `setPushToken` when you're ready.

For the underlying native behavior, see the native
[Android](https://github.com/klaviyo/klaviyo-android-sdk#push-notifications) and
[iOS](https://github.com/klaviyo/klaviyo-swift-sdk#push-notifications) push documentation.

</details>

#### Option A: Manual Token Management with Firebase Messaging (Recommended)

Best if you already use `firebase_messaging`, or if you need more control over token handling (such as to send the token to multiple push providers).

```dart
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:logging/logging.dart';

final _logger = Logger('MyApp');

// Get token from Firebase and pass to Klaviyo
if (Platform.isIOS) {
  String? apnsToken = await FirebaseMessaging.instance.getAPNSToken();

  if (apnsToken != null) {
    await KlaviyoSDK().setPushToken(apnsToken);
    _logger.info('Sent APNs token to Klaviyo');
  } else {
    _logger.warning('APNs token was null. Waiting for refresh...');
  }
} else if (Platform.isAndroid) {
  String? fcmToken = await FirebaseMessaging.instance.getToken();

  if (fcmToken != null) {
    await KlaviyoSDK().setPushToken(fcmToken);
    _logger.info('Sent FCM token to Klaviyo');
  }
}

// Listen for Token Refreshes (Important for long-running apps)
// Note: On iOS, this stream returns the FCM token, not APNs.
// Native APNs token changes are rare, but for Android this is crucial.
if (Platform.isAndroid) {
  FirebaseMessaging.instance.onTokenRefresh.listen((newToken) {
    KlaviyoSDK().setPushToken(newToken);
  });
// On iOS, if the APNs token changes, the OS usually relaunches the app
// or triggers distinct native callbacks.
}
```

On Android, `onTokenRefresh` doesn't fire once you [declare `KlaviyoFlutterPushService` in your app manifest](#using-with-firebase_messaging-or-another-fcm-library). Listen to `onPushToken` for the rotated `KlaviyoPushToken` instead. The native SDK still forwards rotated tokens to Klaviyo by default.

#### Option B: Built-in Registration

The simplest approach — the SDK automatically fetches the push token without requiring `firebase_messaging` as a direct dependency:

```dart
// iOS: Triggers APNs registration and forwards token to Klaviyo
// Android: Fetches the FCM token and registers it with Klaviyo
await KlaviyoSDK().registerForPushNotifications();
```

To receive the token, listen to `onPushToken`. It emits a `KlaviyoPushToken` whose `type` is `KlaviyoPushTokenType.apns` on iOS or `KlaviyoPushTokenType.fcm` on Android. A registration failure arrives as a stream error (a `KlaviyoException` with code `PUSH_TOKEN_ERROR`), so handle it with `onError`:
```dart
KlaviyoSDK().onPushToken.listen(
  (event) => _logger.info('${event.type.name} token received'),
  onError: (Object error) => _logger.warning('Token error: $error'),
);
```

### Typed Push Streams

Push events arrive on one typed stream per concern, the same split `firebase_messaging` uses:

| Stream | Type | Emits |
|---|---|---|
| `onPushToken` | `Stream<KlaviyoPushToken>` | Each push token the platform delivers, typed as APNs or FCM. Registration errors arrive through `onError`. |
| `onPushOpened` | `Stream<KlaviyoPushOpened>` | Once for every tap on a Klaviyo push: the body, an action button, or a push that opens a web URL. |
| `onPushData` | `Stream<KlaviyoPushData>` | Push data received while the app is in the foreground. See [Push Data](#push-data). |

`KlaviyoPushOpened` and `KlaviyoPushData` both expose the full push `payload` and the push's Klaviyo key/value pairs as `keyValuePairs` (null when there are none).

`KlaviyoPushToken` carries the `token` string and its `type`, a `KlaviyoPushTokenType` that is `apns` on iOS or `fcm` on Android. Dispatch on it when your app handles the two token kinds differently:

```dart
KlaviyoSDK().onPushToken.listen((event) {
  switch (event.type) {
    case KlaviyoPushTokenType.apns:
      _logger.info('APNs token received');
    case KlaviyoPushTokenType.fcm:
      _logger.info('FCM token received');
    default:
      _logger.info('${event.type.name} token received');
  }
});
```

`KlaviyoPushTokenType` is not an enum, because later releases may add new kinds, so keep a `default` case when you switch on it.

To register a token you received elsewhere, pass the string itself: `setPushToken(token)`. If the value came from `onPushToken`, that is `event.token`, not the event.

> **Deprecated:** `onPushNotification`, `onPushAction` and the `KlaviyoPushAction` types (`OpenWebUrl`, `ActionButtonTapped`) still work, but they are deprecated in favor of the typed streams and will be removed in 1.0.

Migrating: `onPushNotification`'s `push_token_received` and `push_token_error` events move to `onPushToken`, `push_notification_opened` moves to `onPushOpened`, and `silent_push_received` moves to `onPushData`. Every `onPushAction` event is now an `onPushOpened` event with `tap` set to `KlaviyoPushTap.actionButton` or `KlaviyoPushTap.webUrl`.

### Handling Push Notification Opens

```dart
KlaviyoSDK().onPushOpened.listen((opened) {
  switch (opened.tap) {
    case KlaviyoPushTap.actionButton:
      _logger.info('Button ${opened.button!.id} tapped: ${opened.button!.url}');
    case KlaviyoPushTap.webUrl:
      _logger.info('Web URL push tapped: ${opened.webUrl}');
    default:
      _logger.info('Notification opened: ${opened.payload}');
  }
});
```

One tap emits one event. Before 0.6.0, an iOS action-button or web URL tap emitted both `push_notification_opened` and an `onPushAction` event. `webUrl` is set for a web URL push and for an `open_url` action button. `KlaviyoPushTap` and `KlaviyoPushButtonAction` are not enums, because later releases may add new kinds, so keep a `default` case when you switch on them.

> **Android web-link taps:** a web URL push or an `open_url` button opens the browser without launching your app's activity. The native SDK hands the tap to the plugin directly. If your app is running and subscribed, `onPushOpened` receives the open right away. If Flutter is not ready to receive it, the plugin holds the tap in memory and delivers it once the app subscribes. If the process dies before delivery, Dart gets no event, but the native SDK still tracks the open. The same delivery rules apply to `onPushAction`. Requires Klaviyo Android SDK 4.7.0.

> **Why this stream exists alongside native tracking:** The native SDK's own open-tracking (via the manual `AppDelegate` wiring on iOS, or the opt-outable automatic handling on Android) reports the "Opened Push" event to Klaviyo's backend for analytics and flow triggers — it has no effect on your Flutter app's runtime behavior. This Dart stream is the separate, app-facing signal: it's how your Flutter code learns a notification was tapped, with the payload, so it can react (navigate, update state, log to your own analytics). Native tracking and this stream serve different consumers — Klaviyo's backend vs. your app — so both exist independently, and this stream fires regardless of the Android opt-out.

> **Cold starts and late listeners:** if the app is launched by tapping a notification, the open can arrive before your Dart code subscribes. The SDK holds the most recent open that arrived with no listener and delivers it **once, to the first listener** that subscribes, on `onPushOpened` and on the deprecated `onPushNotification`. Later listeners don't receive it; only one open is held, and a newer open replaces it. `onPushAction` holds the most recent push action the same way, and each new open clears it. Tokens, token errors and push data that arrive with no listener also go to the first listener only. On Android, reopening the app from the Recents screen doesn't re-deliver the tap that originally launched it.

#### Reading the Launch Tap

To read the tap that launched the app at any time, for example from a router that subscribes after another listener has already taken the `onPushOpened` event, call `getInitialPushNotification()`. It is the equivalent of `firebase_messaging`'s `getInitialMessage()`. It returns the same `KlaviyoPushOpened` that `onPushOpened` emits for that tap, with `tap`, `button` and `webUrl` set the same way, or `null` if the app wasn't launched by a push tap:

```dart
Future<String> initialRoute() async {
  final launchTap = await KlaviyoSDK().getInitialPushNotification();
  final url = launchTap?.payload['url'] as String?;
  return url != null ? Uri.parse(url).path : '/';
}
```

It returns the same value on every call for the life of the process, including after a stream listener has received the event. Taps while the app is running never set it, and `resetProfile()` clears it. It's safe to call before `initialize()`. On Android, the value belongs to the Flutter engine that captured the launch tap; if your app runs more than one engine, the others return `null`. Reset does not clear notification opens still queued on the native side. It clears pending push actions on Android but leaves them queued on iOS.

### Push Data

Push data lets your Dart code run when a Klaviyo push arrives, before anyone taps it. It is delivered for:

- every silent push (`content-available: 1`, no banner), commonly used to prefetch content, sync state, or trigger background tasks, and
- every visible push that carries key/value pairs.

A visible push without key/value pairs never delivers push data.

> **iOS requirement**: Enable "Remote notifications" under **Background Modes** in Xcode (covered in [iOS Setup](#ios-setup)).

Each push reaches Dart in exactly one place, chosen by the app's state when the push arrives:

| App state | Where the push goes |
|---|---|
| Foreground | The `onPushData` stream |
| Background | The handler registered with `KlaviyoSDK.onBackgroundPushData` |
| Not running (killed) | The same handler. iOS relaunches the app in the background; Android starts a headless Flutter engine |

This follows `firebase_messaging`'s `onMessage` / `onBackgroundMessage` split. A force-stopped Android app receives nothing until the user opens it again; that is Android behavior. On iOS, a force-quit app gets no pushes until the user reopens it or restarts the device.

A visible push with key/value pairs fires twice by design: first as push data when it arrives, then as `push_notification_opened` on `onPushNotification` when the user taps it. Use push data for work that should happen on arrival and the opened event for navigation.

#### Background handler

Register the handler in `main()` before `runApp`, on every launch:

```dart
@pragma('vm:entry-point')
Future<void> onKlaviyoPushData(KlaviyoPushData data) async {
  final kv = data.keyValuePairs;
  // Refresh content, sync state, etc.
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await KlaviyoSDK.onBackgroundPushData(onKlaviyoPushData);
  runApp(const MyApp());
}
```

Rules for the handler:

- It must be a top-level or static function annotated with `@pragma('vm:entry-point')`. Otherwise `onBackgroundPushData` throws an `ArgumentError`, or release builds strip the function.
- It can't touch UI or in-memory app state. On Android it can run in a separate isolate with no widgets.
- It should finish within about 20 seconds on Android and 25 seconds on iOS. The plugin stops waiting after that, and the OS may suspend or kill the app.
- On Android, when the handler runs in a headless engine, the plugin initializes Klaviyo with the last API key passed to `initialize()` before your handler runs.

With no handler registered, background push data is dropped. On iOS, a push that arrives during a background relaunch, before Dart registers its handler, waits in memory until registration or the 25 second timeout. Nothing is written to disk or replayed on a later launch.

#### Foreground stream

```dart
KlaviyoSDK().onPushData.listen((data) {
  // The app is in the foreground; updating UI is fine here.
  final kv = data.keyValuePairs;
});
```

A visible push with key/value pairs fires twice by design: `onPushData` when it arrives, then `onPushOpened` if the user taps it. A visible push without key/value pairs never fires `onPushData`.

Push data that arrives before your listener subscribes is held in memory and delivered when it does (before `initialize()`, only the most recent one). Nothing survives the process dying.

`KlaviyoPushData.payload` is the full push payload. On Android, FCM data values are strings, so the plugin decodes `_k` and `key_value_pairs` into maps to match iOS; any other JSON-valued field arrives as a string on Android.

The same pushes still arrive on `onPushNotification` as `silent_push_received` events with the raw payload under `data`, so existing listeners keep working.

#### iOS

iOS delivers these pushes through `didReceiveRemoteNotification:fetchCompletionHandler:` in your `AppDelegate.swift`. Klaviyo only sends `content-available` with a visible push that carries key/value pairs when Background Processing is on for the message; with it off, iOS never calls that method for the push. The setup in [iOS Setup](#ios-setup) forwards every push to `KlaviyoFlutterSdkPlugin.shared.handleSilentPush(userInfo:fetchCompletionHandler:)`; the plugin picks out only Klaviyo pushes (`_k` at the top level or under `body`) that are silent or carry key/value pairs, and calls the completion handler for every push. This forwarding step is required: Flutter does forward `didReceiveRemoteNotification` to plugins, but the first plugin that returns `YES` (for example `firebase_messaging`) wins and the rest never see it, so forward it explicitly ([flutter/flutter#155479](https://github.com/flutter/flutter/issues/155479)).

Where key/value pairs reach Dart for a visible push:

- **In the foreground**, they reach `onPushData` either way. The plugin also observes `userNotificationCenter(_:willPresent:withCompletionHandler:)`, which iOS calls for every push shown in the foreground, so Background Processing doesn't matter. If your `willPresent` override doesn't call `super`, call `KlaviyoFlutterSdkPlugin.shared.handleWillPresent(notification)` in it, as in the iOS setup. A push seen by both callbacks reaches `onPushData` once.
- **In the background**, they reach Dart only when Background Processing is on (through `onBackgroundPushData`), or when the user taps the push (`onPushOpened`).

In apps with multiple Flutter engines, only the first engine that calls `onBackgroundPushData` owns the iOS background handler; a second engine's call succeeds but its handler is not used. If the owning engine is destroyed, call `onBackgroundPushData` again from the engine that remains.

Delivery on arrival is best effort on iOS. The system decides whether to wake your app for a `content-available` push, and it throttles or skips these wakes based on battery, Low Power Mode, how often you send them, and whether the user swiped the app away. Don't rely on push data for anything that must happen; for a visible push, the opened event still fires when the user taps it.

#### Android

The plugin's manifest already contributes `KlaviyoFlutterPushService`, an FCM service that routes Klaviyo push data as described above. Every Klaviyo push is an FCM data message, so the service sees visible pushes too and checks them for key/value pairs. No host configuration is required unless your app also uses `firebase_messaging` or another FCM library; then [declare the service in your app manifest](#using-with-firebase_messaging-or-another-fcm-library).

If you also use `firebase_messaging`, its `FlutterFirebaseMessagingService` also registers for `MESSAGING_EVENT`, and Android delivers that intent to only one service. Firebase's `onBackgroundMessage` doesn't depend on it (it runs from a broadcast receiver), but Klaviyo push data does. Check your merged manifest (`app/build/intermediates/merged_manifests/`) to see which service wins:

- If `KlaviyoFlutterPushService` wins, both handlers run for the same Klaviyo push, each in its own engine, in no set order. You can skip Klaviyo pushes that deliver push data in your Firebase handler to avoid handling them twice: `message.data.isKlaviyoNotification` is true for every Klaviyo push, and those that deliver push data either have no `title`/`body` or carry `key_value_pairs`.
- If you can't confirm that, keep handling those pushes in your Firebase handler and make the work idempotent, because Klaviyo's handler may not run at all.

### Action Buttons

Klaviyo push messages can include up to three tappable action buttons, each with a custom label and either a deep link or an open-app action. Buttons are configured in the Klaviyo dashboard — no Flutter or native integration changes are required, and tapping a button dismisses the notification automatically.

If a button is configured with a deep link, your existing [Deep Linking](#deep-linking) setup handles navigation when the user taps it.

### Rich Push

[Rich Push](https://help.klaviyo.com/hc/en-us/articles/16917302437275) lets you add images and videos (iOS only) to push notifications.

- **Android**: No additional setup needed. Refer to the [Android SDK documentation](https://github.com/klaviyo/klaviyo-android-sdk#Rich-Push) for more details.
- **iOS**: Requires a notification service extension. See [Notification Service Extension (iOS)](#notification-service-extension-ios), then the [Rich Push documentation](https://github.com/klaviyo/klaviyo-swift-sdk#rich-push-images--videos).

#### Notification Service Extension (iOS)

Rich push and [badge counts](#badge-count-ios-only) on iOS need a notification service extension that uses the native `KlaviyoSwiftExtension` library. The extension is an Xcode target in your app, so you add the library to it yourself; the Flutter plugin doesn't.

**Swift Package Manager**

1. In Xcode, open `ios/Runner.xcworkspace` and choose **File → New → Target… → Notification Service Extension**. Set its minimum deployment target to the same iOS version as the Runner target.
2. Choose **File → Add Package Dependencies…**, enter `https://github.com/klaviyo/klaviyo-swift-sdk`, and set the dependency rule to **Up to Next Minor Version** from the same version as the plugin's native iOS SDK (see the plugin's [`Package.swift`](ios/klaviyo_flutter_sdk/Package.swift)). Xcode resolves one version of `klaviyo-swift-sdk` for the whole app, so the rule must allow the version the plugin needs.
3. When Xcode asks which products to add, add **`KlaviyoSwiftExtension`** to the notification service extension target only. Don't add it to Runner. If you use [Mobile Inbox](#mobile-inbox), also add **`KlaviyoInboxExtension`** to the extension target.
4. Replace the generated `NotificationService.swift` with the Klaviyo implementation from the [iOS SDK Rich Push guide](https://github.com/klaviyo/klaviyo-swift-sdk#rich-push-images--videos). It imports `KlaviyoSwiftExtension` and calls `KlaviyoExtensionSDK.handleNotificationServiceDidReceivedRequest`. The example app's [`NotificationService.swift`](example/ios/NotificationServiceExtension/NotificationService.swift) is a working copy. If you reuse the example, omit the `storeCustomValues` call and helper; they exist only to display push data in the test app.
5. For badge counts, add the same App Group to Runner and the extension, as described in the [badge count documentation](https://github.com/klaviyo/klaviyo-swift-sdk?tab=readme-ov-file#badge-count).

**CocoaPods**

Add the extension target in Xcode as in step 1. Then add the pod to `ios/Podfile`, in the same Podfile as the two Klaviyo `source` lines from [iOS Setup](#ios-setup), and run `pod install`. Use the same version requirement as the plugin's `KlaviyoSwift` dependency in its [podspec](ios/klaviyo_flutter_sdk.podspec):

```ruby
target 'NotificationServiceExtension' do
  use_frameworks!
  pod 'KlaviyoSwiftExtension', 'X.Y.Z' # the exact KlaviyoSwift version from the plugin's podspec
end
```

If you use [Mobile Inbox](#mobile-inbox), also add `pod 'KlaviyoInboxExtension'` with the same version to this target.

Steps 4 and 5 are the same.

### Badge Count (iOS Only)

Klaviyo supports setting or incrementing the badge count on iOS push notifications. This requires a notification service extension and app group — see [Notification Service Extension (iOS)](#notification-service-extension-ios) and the [badge count documentation](https://github.com/klaviyo/klaviyo-swift-sdk?tab=readme-ov-file#badge-count).

Android handles badge counts automatically.

## In-App Forms

In-app forms — these are configured in the Klaviyo dashboard and rendered automatically by the SDK. No Flutter or native integration changes are required to support new presentation styles.

```dart
// Register with default session timeout (1 hour)
await KlaviyoSDK().registerForInAppForms();
```
```dart
// Register with a custom session timeout
final config = InAppFormConfig(
  sessionTimeoutDuration: Duration(minutes: 30),
);
await KlaviyoSDK().registerForInAppForms(configuration: config);
```
```dart
// Register with infinite session timeout (no timeout)
final infiniteConfig = InAppFormConfig.infinite();
await KlaviyoSDK().registerForInAppForms(configuration: infiniteConfig);
```
```dart
// Unregister from in-app forms
await KlaviyoSDK().unregisterFromInAppForms();
```

The `sessionTimeoutDuration` controls how long forms remain eligible to display after app backgrounding. For more details, see the native SDK documentation: [Android](https://github.com/klaviyo/klaviyo-android-sdk#in-app-messages) | [iOS](https://github.com/klaviyo/klaviyo-swift-sdk#in-app-messages)

### Personalized Forms Authentication

> Available in Flutter SDK 0.4.0 and higher, using native Android SDK 4.6.0 and iOS SDK 5.5.0 or later.

Personalized In-App Forms show content from the signed-in user's Klaviyo profile. Your app proves who the user is with a JSON Web Token (JWT).

To set up personalization, see [Set up authentication for dynamic content in forms](https://developers.klaviyo.com/en/docs/set_up_authentication_for_dynamic_content_in_forms) for the OAuth and token endpoint setup, and [How to add dynamic content to a form](https://help.klaviyo.com/hc/en-us/articles/60520185362971) for building the form.

Set up an authenticated endpoint on your backend that gets a fresh client token for the signed-in user from Klaviyo through OAuth token exchange. Keep your OAuth client secret and server token on your server. The client token carries the `iat` and `exp` claims the SDK uses to schedule refreshes, and is tied to the email your backend sends in the exchange. Use the same email you identify the profile with in the SDK. Keep the SDK's profile identifiers in sync with the signed-in user (see [Profile Management](#profile-management)).

After initializing the SDK, register an `AuthTokenProvider` that fetches a token from your backend:

```dart
await KlaviyoSDK().registerAuthTokenProvider(() async {
  // Replace authService with your own backend client.
  return await authService.fetchKlaviyoJWT().timeout(
    const Duration(seconds: 10),
  );
});
```

Register the provider once and keep it registered across profile changes. Read the current signed-in user on every invocation and fetch a fresh JWT each time; do not cache tokens in the provider.

On logout, clear the SDK profile:

```dart
await KlaviyoSDK().resetProfile();
```

A form that is already open keeps its token until it expires, whether you call `resetProfile()` or `unregisterAuthTokenProvider()`. `unregisterAuthTokenProvider()` turns personalization off. It is not a logout.

#### Provider requirements

The SDK does not time out your provider, so your code must:

- **Complete with a JWT or throw.** Do not leave the `Future<String>` returned by your provider pending.
- **Report errors by throwing.** Throw instead of returning an empty or placeholder token.
- **Bound your own work.** Apply a timeout to every network call. A provider that never completes blocks later token fetches until you register, unregister, or reset the profile.
- **Fail fast.** If you cannot produce a token, for example when no user is signed in, throw instead of waiting or retrying.
- **Preserve connectivity failures.** A Dart `SocketException` is automatically classified as a connectivity failure so the native SDK can retry after reconnect. Rethrow it without wrapping it. If you use another networking client, throw an error object with a boolean `isConnectivityError` getter returning `true` for connectivity failures. An explicit `false` opts out of this classification; other errors are treated as non-connectivity failures.

For the equivalent native integration guides, see [Android Personalized Forms Authentication](https://github.com/klaviyo/klaviyo-android-sdk#personalized-forms-authentication) and [iOS Personalized Forms Authentication](https://github.com/klaviyo/klaviyo-swift-sdk#personalized-forms-authentication).

### Previewing Draft Forms on a Device

> Available in Flutter SDK 0.6.0 and higher, by push or by preview link.

There are two ways to preview a draft form in your app. Push is the preferred one.

Push: in the form editor, choose **Preview on device** > **Send push** and send it to a saved test device. Tap the notification and the draft form opens in your app. A push preview needs only the standard Klaviyo push setup (see [Push Notifications](#push-notifications)). The native SDK handles the tap, so your app needs no preview code.

Preview link or token: the **Preview on device** dialog also gives you a short-lived preview token, a QR code, and a preview link for the draft form. Start a preview from a pasted token with `startFormsPreview`, and call `endFormsPreview` to return to published forms. Starting or ending a preview restarts in-app forms, like unregistering and registering again. If you haven't called `registerForInAppForms` yet, the preview starts when you do.

```dart
await KlaviyoSDK().startFormsPreview(token); // start a draft preview
await KlaviyoSDK().endFormsPreview(); // back to published forms
```

The preview link is a deep link into your app with a `klaviyo-forms-preview` query parameter. Pass deep links to `handleFormsPreviewLink` before your own routing: it returns `true` only when the native SDK started a preview, and returns `false`, changing nothing, for every other link and on any failure. It never throws, so it is safe to call before `initialize()` for cold-start links. With go_router, check it in your `redirect`:

```dart
redirect: (context, state) async {
  if (await KlaviyoSDK().handleFormsPreviewLink(state.uri)) {
    return state.matchedLocation; // stay put
  }
  // Your own deep link handling
  return null;
},
```

Both work before or after `registerForInAppForms()`. Preview tokens only read a saved draft and expire after 30 minutes. The native SDKs keep them in memory only and never log them.

### Monitoring Form Lifecycle Events

> Available in Flutter SDK 0.2.0 and higher. For the equivalent API on other platforms, see the [Android SDK](https://github.com/klaviyo/klaviyo-android-sdk#in-app-messages) and [iOS SDK](https://github.com/klaviyo/klaviyo-swift-sdk#in-app-messages) documentation.

Subscribe to `onFormLifecycleEvent` to observe in-app form lifecycle changes. This is useful for forwarding form engagement data to a third-party analytics platform such as Amplitude, Segment, or Mixpanel, or for triggering app-specific logic when a form is shown or dismissed.

Events are delivered on the main isolate (Flutter's UI thread) via the native `EventChannel`, in the same order they are emitted by the native SDK.

```dart
import 'dart:async';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';
import 'package:logging/logging.dart';

final _logger = Logger('MyApp');

// Subscribe to form lifecycle events
final StreamSubscription<FormLifecycleEvent> subscription =
    KlaviyoSDK().onFormLifecycleEvent.listen((event) {
  switch (event) {
    case FormShown():
      _logger.info('Form shown — id: ${event.formId}, name: ${event.formName}');
    case FormDismissed():
      _logger.info('Form dismissed — id: ${event.formId}, name: ${event.formName}');
    case FormCtaClicked():
      _logger.info(
        'CTA tapped — id: ${event.formId}, name: ${event.formName}, '
        'button: "${event.buttonLabel}", url: ${event.deepLinkUrl}',
      );
  }
});

// Cancel when no longer needed (e.g. in dispose())
subscription.cancel();
```

**Field reference:**

| Field | Type | Subtypes | Notes |
|-------|------|----------|-------|
| `formId` | `String` | All | Unique identifier for the form |
| `formName` | `String` | All | Display name configured in Klaviyo dashboard |
| `buttonLabel` | `String` | `FormCtaClicked` only | Label of the tapped CTA button |
| `deepLinkUrl` | `String` | `FormCtaClicked` only | Deep link URL configured for the CTA |

## Push Action Events

> **Deprecated:** `onPushAction` will be removed in 1.0. Use [`onPushOpened`](#handling-push-notification-opens), which emits one event per tap and carries the tapped button (`button`) or web URL (`webUrl`).

Subscribe to `onPushAction` to observe taps on Klaviyo pushes that carry an **Open External URL** (`open_url`) action or **action buttons**. Events are typed via the sealed `KlaviyoPushAction` class, so Dart pattern matching is exhaustive.

This stream is **observation-only**: the native SDK still performs all navigation (opening the URL, launching the app, or routing the deep link) with no integration changes required — as described in [Action Buttons](#action-buttons). `onPushAction` simply lets your app react in parallel (analytics, in-app routing, UI updates).

```dart
import 'dart:async';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';
import 'package:logging/logging.dart';

final _logger = Logger('MyApp');

final StreamSubscription<KlaviyoPushAction> subscription =
    KlaviyoSDK().onPushAction.listen((action) {
  switch (action) {
    case OpenWebUrl():
      _logger.info('Open external URL: ${action.url}');
    case ActionButtonTapped():
      _logger.info(
        'Action button "${action.label}" (${action.action}) — '
        'id: ${action.buttonId}, url: ${action.url}',
      );
  }
});

// Cancel when no longer needed (e.g. in dispose())
subscription.cancel();
```

**Field reference:**

| Field | Type | Subtypes | Notes |
|-------|------|----------|-------|
| `url` | `String` | `OpenWebUrl` | The external URL. May be `http(s)` or a special scheme such as `mailto:`, `tel:`, `sms:` |
| `buttonId` | `String` | `ActionButtonTapped` | Identifier of the tapped action button |
| `label` | `String` | `ActionButtonTapped` | Display label of the tapped button |
| `action` | `String` | `ActionButtonTapped` | One of `open_app`, `deep_link`, `open_url` |
| `url` | `String?` | `ActionButtonTapped` | URL for `deep_link` / `open_url` buttons; `null` for `open_app` |

> **Platform behavior:** The native SDK handles navigation. These events let your app respond to taps on both platforms. On **Android**, a web-link tap opens the browser without launching your app's activity. If Flutter isn't listening yet, the plugin holds the tap in memory until your app returns and subscribes. A newer push open clears the held tap. If Android kills the process before delivery, Dart gets no event. The native SDK still tracks Opened Push.

> **Cold starts:** a push action that arrives before you subscribe is buffered and delivered once, to the first listener that subscribes. See the note under [Handling Push Notification Opens](#handling-push-notification-opens).

## Deep Linking

Klaviyo supports [Deep Links](https://help.klaviyo.com/hc/en-us/articles/14750403974043) for tracking link clicks and navigating to specific content within your app. This works with push notifications, in-app messages, and Klaviyo tracking links.

### Prerequisites

1. Set up deep linking in your Flutter app using a routing package:
   - [go_router](https://pub.dev/packages/go_router) (recommended by Flutter team)
   - [app_links](https://pub.dev/packages/app_links) or [uni_links](https://pub.dev/packages/uni_links)
   - Flutter's built-in `WidgetsBindingObserver`

2. Configure platform-specific deep linking (see below).

### iOS Deep Linking

**Custom URL Schemes** (e.g., `myapp://product/123`)

Follow steps 1 & 2 ("Register the URL scheme" and "Whitelist your URL scheme") under the [Handling URL Schemes](https://github.com/klaviyo/klaviyo-swift-sdk#handling-url-schemes) section of the Swift SDK README.

> `FlutterAppDelegate` handles `application(_:open:options:)` and forwards custom URL scheme deep links to Flutter automatically. No additional native code is required.

**Klaviyo Universal Tracking Links** (e.g., `https://trk.yourdomain.com/u/abc123`)

Follow steps 1 & 2 ("Configure Universal Links in your Klaviyo account" and "Add the Associated Domains Entitlement") under the [Handling Universal Links](https://github.com/klaviyo/klaviyo-swift-sdk?tab=readme-ov-file#handling-universal-links) section of the Swift SDK README.

> `FlutterAppDelegate` implements `application(_:continue:restorationHandler:)` and forwards universal links to Flutter automatically.

Once universal links are arriving in your Flutter app, call handleUniversalTrackingLink from your router to let the Klaviyo SDK resolve tracking URLs.
See the [go_router integration](https://github.com/klaviyo/klaviyo-flutter-sdk#Handling-Tracking-Links-with-go_router) section for an example.

### Android Deep Linking

The [example AndroidManifest.xml](example/android/app/src/main/AndroidManifest.xml#L31-L60) demonstrates all three types of deep links:

**Custom URL Schemes** (e.g., `myapp://product/123`)

Add to your `MainActivity` in `AndroidManifest.xml`:

```xml
<intent-filter>
    <action android:name="android.intent.action.VIEW" />
    <category android:name="android.intent.category.DEFAULT" />
    <category android:name="android.intent.category.BROWSABLE" />
    <data android:scheme="YOUR_CUSTOM_SCHEME" />
</intent-filter>
```

Additionally, this can be configured natively on Flutter. Just be sure that the deeplink path you use for actions matches your app package schema.

**App Links** (e.g., `https://yourdomain.com/product/123`)

```xml
<intent-filter android:autoVerify="true">
    <action android:name="android.intent.action.VIEW" />
    <category android:name="android.intent.category.DEFAULT" />
    <category android:name="android.intent.category.BROWSABLE" />
    <data android:scheme="https" />
    <data android:host="yourdomain.com" />
</intent-filter>
```

**Klaviyo Universal Tracking Links** (e.g., `https://trk.yourdomain.com/u/abc123`)

```xml
<intent-filter android:autoVerify="true">
    <action android:name="android.intent.action.VIEW" />
    <category android:name="android.intent.category.DEFAULT" />
    <category android:name="android.intent.category.BROWSABLE" />
    <data android:scheme="https" />
    <data android:host="trk.send.yourdomain.com" />
    <data android:pathPrefix="/u/" />
</intent-filter>
```

**Testing deep links:**

```bash
# Custom URL scheme
adb shell am start -W -a android.intent.action.VIEW -d "myapp://product/123" com.your.package

# App link
adb shell am start -W -a android.intent.action.VIEW -d "https://yourdomain.com/product/123" com.your.package
```

For complete Android App Links setup including domain verification, see the [Android SDK Deep Linking Guide](https://github.com/klaviyo/klaviyo-android-sdk#deep-linking).

### Handling Tracking Links with go_router

Use go_router's `redirect` callback to pass URLs to Klaviyo for tracking:

```dart
import 'package:go_router/go_router.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

final router = GoRouter(
  routes: [
    GoRoute(
      path: '/',
      builder: (context, state) => HomeScreen(),
      routes: [
        GoRoute(
          path: 'product/:id',
          builder: (context, state) => ProductScreen(
            productId: state.pathParameters['id']!,
          ),
        ),
      ],
    ),
  ],
  redirect: (context, state) {
    // Fire-and-forget — Klaviyo tracks the link in the background
    KlaviyoSDK().handleUniversalTrackingLink(state.uri.toString());
    return null;
  },
);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await KlaviyoSDK().initialize(apiKey: 'YOUR_API_KEY');

  runApp(MaterialApp.router(routerConfig: router));
}
```

**How It Works**

1. **URL arrives** via go_router's routing system
2. **`redirect` callback fires** with the URL
3. **Call `handleUniversalTrackingLink()`** - validates and returns immediately
4. **Returns `true`** if it's a Klaviyo tracking link (format: `https://domain/u/...`), `false` otherwise
5. **Native SDK tracks** the click event in the background (fire-and-forget)
6. **Native SDK resolves** the link and your Flutter routing library handles the final destination

**Note**: `handleUniversalTrackingLink()` is synchronous - it validates the URL and returns a bool immediately, while the native tracking happens asynchronously in the background.

`handleUniversalTrackingLink()` never throws, including before `initialize()`, and resolves the link right away on both platforms. If that resolve fails before `initialize()`, Android queues the click and retries it, but iOS drops it unless the native SDK's pre-init disk capture is enabled, so the click isn't recorded. The click is tracked as soon as you call it, before any profile is identified, which can create an anonymous profile in Klaviyo. If your app must wait for consent before tracking, keep the URL and call `handleUniversalTrackingLink()` once consent is given.

## Geofencing

The Klaviyo Flutter SDK supports geofencing for location-based event tracking. On Android, the full location module is **not included by default**. On iOS, it depends on how the app pulls in the plugin: Swift Package Manager builds include it automatically, and CocoaPods builds need to opt in. See [Enabling Geofencing](#enabling-geofencing) for setup.

```dart
// Start monitoring geofences (requires location permissions)
await KlaviyoSDK().registerGeofencing();
```
```dart
// Stop monitoring all geofences
await KlaviyoSDK().unregisterGeofencing();
```

If the app doesn't include the full location module, `registerGeofencing()` and `unregisterGeofencing()` complete without throwing and do nothing. The SDK logs a warning with error code `GEOFENCING_NOT_AVAILABLE` and how to enable the module, through the `KlaviyoSDK` logger from `package:logging`. On Android, the native SDK also logs an error to Logcat.

## Mobile Inbox

Mobile Inbox keeps the Klaviyo pushes this device has received, so your app can show them in an inbox screen you build. The SDK captures each push on the device and stores it locally (up to 100 messages per company, newest kept). It never renders UI, never opens a message's destination, and never sends read or archived state to Klaviyo: those are local to this device.

> Mobile Inbox is available in Flutter SDK version 0.7.0, using native Android SDK 4.8.0 and iOS SDK 5.8.0 or later.

### Prerequisites

Capture happens natively, because Dart cannot run while a push is being delivered. Begin by reviewing the Mobile Inbox
setup in the README from each native Klaviyo SDK:

- [Android](https://github.com/klaviyo/klaviyo-android-sdk?tab=readme-ov-file#mobile-inbox)
- [iOS](https://github.com/klaviyo/klaviyo-swift-sdk?tab=readme-ov-file#mobile-inbox)

### Module Configuration

Mobile Inbox is off by default. Turn it on for each platform your app ships on.

**Android** — add to `android/gradle.properties`:

```properties
klaviyoIncludeInbox=true
```

**iOS** — the switch is `KLAVIYO_INCLUDE_INBOX`, for both CocoaPods and Swift Package Manager. Follow the steps for the one your app uses.

#### iOS with CocoaPods

1. Add this line at the top of `ios/Podfile`, before `flutter_install_all_ios_pods`:

   ```ruby
   ENV['KLAVIYO_INCLUDE_INBOX'] = 'true'
   ```

2. Add the `KlaviyoInboxExtension` pod to your Notification Service Extension target (see [Notification Service Extension (iOS)](#notification-service-extension-ios)). Use the exact `KlaviyoSwift` version from the plugin's [podspec](ios/klaviyo_flutter_sdk.podspec):

   ```ruby
   target 'NotificationServiceExtension' do
     use_frameworks!
     pod 'KlaviyoSwiftExtension', 'X.Y.Z'
     pod 'KlaviyoInboxExtension', 'X.Y.Z' # the exact KlaviyoSwift version from the plugin's podspec
   end
   ```

3. Run `pod install` in `ios/`.

#### iOS with Swift Package Manager

1. Set `KLAVIYO_INCLUDE_INBOX=true` in the environment of every iOS build. Swift Package Manager reads it when it loads the plugin's package.
   - From the command line: `KLAVIYO_INCLUDE_INBOX=true flutter run` or `KLAVIYO_INCLUDE_INBOX=true flutter build ios`. You can also export it in your shell profile.
   - In CI: set it as an environment variable on the iOS build job.
   - From an app opened from the Dock or Finder, such as Xcode (including Product > Archive), VS Code or Android Studio: these apps don't read your shell profile. Run `launchctl setenv KLAVIYO_INCLUDE_INBOX true`, then quit and reopen the app. The setting lasts until you restart your Mac. Opening the app from a terminal that has the variable set also works.
   - If the variable is missing from a build, that build leaves Mobile Inbox out without a build warning. Inbox calls then fail with `KlaviyoInboxErrorReason.unavailable`, and the error message tells you to set the switch.
2. After you turn the switch on or off, run `flutter clean` and delete your app's folder in `~/Library/Developer/Xcode/DerivedData`. Otherwise Xcode can keep using the old setting.
3. In Xcode, add the `KlaviyoInboxExtension` product from `klaviyo-swift-sdk` to your Notification Service Extension target, the same way you added `KlaviyoSwiftExtension` (see [Notification Service Extension (iOS)](#notification-service-extension-ios)). Don't add it to Runner.

#### Without the switch

If the switch is off, inbox methods throw a `KlaviyoInboxException` with `KlaviyoInboxErrorReason.unavailable`, and `KlaviyoSDK.inboxChanged` never fires.

### Setup

Android needs nothing beyond the module configuration above: the plugin's FCM service captures Klaviyo pushes. Keep `KlaviyoFlutterPushService` as the only service handling `MESSAGING_EVENT` (see [Android Setup](#android-setup)).

On iOS, capture runs in your Notification Service Extension. These steps are the same for CocoaPods and Swift Package Manager:

1. Add the same App Group to Runner and the extension, as described in the [native iOS README](https://github.com/klaviyo/klaviyo-swift-sdk?tab=readme-ov-file#mobile-inbox). Inbox storage lives in the App Group.
2. Call capture for each push, before your other work.

The capture call goes in your `NotificationService` class, in `didReceive(_:withContentHandler:)`, before Klaviyo's rich push handling:

```swift
// Mobile Inbox only. If your app doesn't turn on inbox, leave out this import,
// the capture call, and the KlaviyoInboxExtension library.
import KlaviyoInboxExtension

override func didReceive(
    _ request: UNNotificationRequest,
    withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
) {
    let userInfo = request.content.userInfo
    Task {
        await KlaviyoInboxExtensionSDK.capture(userInfo: userInfo)
        // ...then Klaviyo's rich push handling, as before
    }
}
```

For a runnable reference, see the example app's [NotificationService.swift](example/ios/NotificationServiceExtension/NotificationService.swift).

> **Note:** Capture is best-effort. A push is not captured when notifications are not allowed for your app, when the iOS App Group is missing or misconfigured, or when the store write takes longer than one second. The notification is still delivered.

### Fetching Messages

Reads cover the company the SDK was initialized with, so they return empty results until `initialize()` has run.

`fetchInboxPage()` returns one page of messages, newest first. By default a page holds messages that are not archived, read or unread. Set the page size (1-100, default 20) or filter by read and archived state, and pass `nextCursor` from one page into the next call to keep paging. `fetchInboxUnreadCount()` returns the count of unread, unarchived messages, which is what an inbox badge might show.

```dart
// The first page, then the next one.
final page = await KlaviyoSDK().fetchInboxPage(pageSize: 20);
if (page.nextCursor != null) {
  final nextPage = await KlaviyoSDK().fetchInboxPage(cursor: page.nextCursor);
}

// Unread messages that are not archived.
await KlaviyoSDK().fetchInboxPage(readFilter: InboxReadFilter.unread);

// Only push messages (the default, null, returns every type).
await KlaviyoSDK().fetchInboxPage(types: {InboxMessageType.push});

final unread = await KlaviyoSDK().fetchInboxUnreadCount();

// Count only the types your inbox screen shows.
final unreadPushes = await KlaviyoSDK().fetchInboxUnreadCount(
  types: {InboxMessageType.push},
);
```

`fetchInboxPage`, `fetchInboxUnreadCount`, `clearInbox` and `InboxFilter` take an optional `types` set. `null` means every type, including `InboxMessageType.unknown`, and an empty set matches nothing. A cursor is only valid with the filters and `types` it was returned under. A failure throws a `KlaviyoInboxException`, and `reason` says which kind.

A message has an envelope and typed `content`. Switch on `content` to reach a push's `actions` and `customData`:

```dart
switch (message.content) {
  case PushContent(:final actions, :final customData):
    // The buttons and custom data a push carried.
  case UnknownContent(:final rawType, :final json):
    // A type this version has no case for, kept verbatim.
}
```

A push's `badge` is what the push set for the app icon, not the inbox's unread count: use `fetchInboxUnreadCount()` for that.

### Updating Message State

Read and archived state are independent, and are stored on the device only. `message.state` is what a message is now; an `InboxMessageStateChange` is the change you ask for. Use `updateInboxMessageState` for one message, `updateInboxMessageStatesByIds` for a list, or `updateInboxMessageStates` with an `InboxFilter` to change many at once. Bulk calls return how many messages actually changed, and repeating a call returns 0.

```dart
// One message
await KlaviyoSDK().updateInboxMessageState(message.id, InboxMessageStateChange.read);

// Archive several messages by ID
await KlaviyoSDK().updateInboxMessageStatesByIds(
  InboxMessageStateChange.archived,
  selectedIds,
);

// Mark every unread message as read
await KlaviyoSDK().updateInboxMessageStates(
  InboxMessageStateChange.read,
  InboxFilter.where(
    InboxReadFilter.unread,
    InboxArchiveFilter.active,
    types: {InboxMessageType.push},
  ),
);
```

`clearInbox()` removes the current company's messages from this device, without resetting the profile, and returns how many were removed. Pass `types` to remove only those types. `resetProfile()` also clears the inbox (see [Profile Reset](#profile-reset-logout)).

### Observing Changes

`KlaviyoSDK().inboxChanged` fires when a push is captured, a message's state changes, or messages are cleared. The event carries no data: fetch the page you are showing again. Changes that happen while the app is suspended are not replayed, so also fetch on launch and when the app resumes.

```dart
final subscription = KlaviyoSDK().inboxChanged.listen((_) {
  // Fetch again here
});

// Later, e.g. when the screen is disposed
await subscription.cancel();
```

### Tracking Clicks

When the user taps a message, or one of its buttons, call `trackInboxMessageClick`. It records a **Clicked Inbox Message** event, and does not mark the message read or open its destination. Navigating to `message.defaultDestination` or `action.destination` (a button from a `PushContent`'s `actions`) stays with your app.

```dart
// The user tapped the message
await KlaviyoSDK().trackInboxMessageClick(message.id);

// The user tapped one of its buttons
await KlaviyoSDK().trackInboxMessageClick(message.id, actionId: action.id);
```

## Optional Module Configuration

### Enabling Geofencing

The SDK includes lightweight location interfaces by default but requires the full location module for geofencing to work.

**Android** — add to `android/gradle.properties`:

```properties
klaviyoIncludeLocation=true
```

This includes the full `location` module with Google Play Services and adds the following permissions to your merged manifest:
- `android.permission.ACCESS_FINE_LOCATION`
- `android.permission.ACCESS_COARSE_LOCATION`
- `android.permission.ACCESS_BACKGROUND_LOCATION`

**iOS (Swift Package Manager)** — no flag is needed. The plugin's Swift package always links `KlaviyoLocation`, and the `KLAVIYO_INCLUDE_LOCATION` flag has no effect.

**iOS (CocoaPods)** — add to `ios/Podfile` before `flutter_install_all_ios_pods`:

```ruby
ENV['KLAVIYO_INCLUDE_LOCATION'] = 'true'
```

This includes the `KlaviyoLocation` pod.

With either dependency manager, add location permission descriptions and the `location` background mode to `Info.plist`:

```xml
<key>NSLocationWhenInUseUsageDescription</key>
<string>We use your location for geofencing features.</string>

<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>
<string>We need background location for geofence monitoring.</string>

<key>UIBackgroundModes</key>
<array>
    <string>location</string>
</array>
```

> **Note:** Geofencing needs `location` under `UIBackgroundModes`. The native location module turns on background location updates when geofencing starts. Without the `location` background mode, iOS won't allow background location updates (it raises `NSInternalInconsistencyException`), so geofencing won't start. If your app already declares `UIBackgroundModes` (for example `remote-notification` for push), add `location` to the existing array.

### Disabling In-App Forms

In-app forms are **enabled by default**. To opt out (for a smaller SDK footprint):

**Android** — add to `android/gradle.properties`:

```properties
klaviyoIncludeForms=false
```

**iOS (Swift Package Manager)** — forms can't be turned off. The plugin's Swift package always links `KlaviyoForms`, and the `KLAVIYO_INCLUDE_FORMS` flag has no effect.

**iOS (CocoaPods)** — add to `ios/Podfile` before `flutter_install_all_ios_pods`:

```ruby
ENV['KLAVIYO_INCLUDE_FORMS'] = 'false'
```

Without the forms module, forms methods complete without throwing and do nothing. The SDK logs a warning with error code `FORMS_NOT_AVAILABLE` and how to enable the module, through the `KlaviyoSDK` logger from `package:logging`. On Android, the native SDK also logs an error to Logcat. Two methods differ: `handleFormsPreviewLink()` returns `false`, and `startFormsPreview()` logs a generic failure message without the error code.

## Profile Reset (Logout)

```dart
// Reset profile when user logs out
await KlaviyoSDK().resetProfile();
```

## SDK Logging

SDK logging is enabled by default. To silence all Klaviyo SDK logging (native and Dart-side) at runtime:

```dart
await KlaviyoSDK().setLoggingEnabled(false); // silence all SDK logging
final enabled = await KlaviyoSDK().isLoggingEnabled(); // read current state
```

Both methods can be called before `initialize()` — useful for suppressing logs emitted during SDK startup. `isLoggingEnabled()` reports the native SDK's current logging state, and both methods throw a `KlaviyoException` if the native call fails.

Platform notes:

- **iOS**: The toggle does not affect `KlaviyoSwiftExtension` (used for rich push), which runs in a separate app-extension process.
- **Android**: The native SDK uses log levels rather than a boolean toggle. Disabling sets the level to `None`; re-enabling restores the level that was in effect before it was disabled (or the SDK default if it was never enabled at runtime). For finer-grained control of native log verbosity, use the [`com.klaviyo.core.log_level` manifest tag](#android).

## API Reference

### KlaviyoSDK

The main SDK class. All methods are accessed via `KlaviyoSDK()`.

#### Initialization

| Method | Description |
|--------|-------------|
| `initialize({required String apiKey})` | Initialize the SDK |

#### Profile

| Method | Description |
|--------|-------------|
| `setProfile(KlaviyoProfile profile)` | Set a complete user profile |
| `setEmail(String email)` | Set user email |
| `setPhoneNumber(String phoneNumber)` | Set user phone number |
| `setExternalId(String externalId)` | Set external user ID |
| `getEmail()` | Get user email |
| `getPhoneNumber()` | Get user phone number |
| `getExternalId()` | Get external user ID |
| `setProfileProperties(Map<String, dynamic> properties)` | Set profile properties. [Standard attribute keys](#standard-profile-attributes) map to standard fields; other keys are custom |
| `setProfileAttribute(String propertyKey, dynamic value)` | Set a single profile attribute |
| `resetProfile()` | Reset user profile (logout) |

#### Events

| Method | Description |
|--------|-------------|
| `createEvent(KlaviyoEvent event)` | Track a profile activity event |

#### Subscriptions

| Method | Description |
|--------|-------------|
| `createSubscription(KlaviyoSubscription subscription)` | Subscribe the current profile to a list and record its consent |

#### Push Notifications

| Method | Description |
|--------|-------------|
| `registerForPushNotifications()` | Register for push (iOS: APNs, Android: FCM) |
| `setPushToken(String token)` | Set push token manually |
| `getPushToken()` | Get current push token |
| `setBadgeCount(int count)` | Set badge count (iOS only) |

#### In-App Forms

| Method | Description |
|--------|-------------|
| `registerForInAppForms({InAppFormConfig? configuration})` | Register for in-app forms |
| `unregisterFromInAppForms()` | Unregister from in-app forms |
| `startFormsPreview(String token)` | Start a draft forms preview session, restarting forms if registered |
| `endFormsPreview()` | End the forms preview session, restarting forms with published forms |
| `handleFormsPreviewLink(Uri url)` | Start a forms preview from a `klaviyo-forms-preview` deep link; returns `true` only when the native SDK started the preview, never throws |

#### Geofencing

| Method | Description |
|--------|-------------|
| `registerGeofencing()` | Begin monitoring geofences |
| `unregisterGeofencing()` | Stop monitoring geofences |

#### Mobile Inbox

| Method | Description |
|--------|-------------|
| `fetchInboxPage({int pageSize, String? cursor, InboxReadFilter readFilter, InboxArchiveFilter archiveFilter, Set<InboxMessageType>? types})` | One page of messages, newest first; archived messages are hidden by default |
| `fetchInboxUnreadCount({Set<InboxMessageType>? types})` | Count of messages that are unread and not archived |
| `updateInboxMessageState(String messageId, InboxMessageStateChange state)` | Put one message into a state; returns `false` if the device has no such message |
| `updateInboxMessageStates(InboxMessageStateChange state, InboxFilter filter)` | Put every message matching a filter (read state, archived state, and optionally types) into a state; returns how many changed |
| `updateInboxMessageStatesByIds(InboxMessageStateChange state, List<String> messageIds)` | Put the listed messages into a state; returns how many changed |
| `trackInboxMessageClick(String messageId, {String? actionId, Map<String, Object>? properties})` | Record a `Clicked Inbox Message` event; returns whether it was queued |
| `clearInbox({Set<InboxMessageType>? types})` | Remove every message for the current company; returns how many were removed |
| `inboxChanged` | `Stream<void>` that fires when the inbox may have changed |

#### Deep Linking

| Method | Description |
|--------|-------------|
| `handleUniversalTrackingLink(String url)` | Handle Klaviyo tracking links, returns `bool` |

#### Other

| Method | Description |
|--------|-------------|
| `setLoggingEnabled(bool enabled)` | Enable/disable SDK logging (native + Dart), callable before `initialize()`; does not affect iOS `KlaviyoSwiftExtension` — see [SDK Logging](#sdk-logging) |
| `isLoggingEnabled()` | Whether native SDK logging is enabled, returns `Future<bool>` |

#### Properties

| Property | Type | Description |
|----------|------|-------------|
| `isInitialized` | `bool` | Whether the SDK is initialized |
| `apiKey` | `String?` | Current API key |
| `onPushToken` | `Stream<KlaviyoPushToken>` | Each push token the platform delivers, typed as APNs or FCM |
| `onPushOpened` | `Stream<KlaviyoPushOpened>` | One event per tap on a Klaviyo push |
| `onPushData` | `Stream<KlaviyoPushData>` | Push data received in the foreground |
| `onPushNotification` | `Stream<Map<String, dynamic>>` | Push notification events (deprecated) |
| `onFormLifecycleEvent` | `Stream<FormLifecycleEvent>` | Typed in-app form lifecycle events |
| `onPushAction` | `Stream<KlaviyoPushAction>` | Typed `open_url` / action-button push tap events (deprecated) |

### Models

#### KlaviyoPushToken

```dart
KlaviyoPushToken({
  required String token,
  required KlaviyoPushTokenType type,
})
```

`KlaviyoPushTokenType.apns` is the iOS token; `KlaviyoPushTokenType.fcm` is the Android token.

#### KlaviyoProfile

```dart
KlaviyoProfile({
  String? email,
  String? phoneNumber,
  String? externalId,
  String? firstName,
  String? lastName,
  String? organization,
  String? title,
  String? image,
  KlaviyoLocation? location,
  Map<String, dynamic>? properties,
})
```

#### KlaviyoEvent

```dart
KlaviyoEvent({
  required EventMetric name,
  Map<String, dynamic>? properties,
  double? value,
  String? valueCurrency,
  String? uniqueId,
})

// Convenience constructor for custom events
KlaviyoEvent.custom({
  required String metric,
  Map<String, dynamic>? properties,
  double? value,
  String? valueCurrency,
  String? uniqueId,
})
```

#### KlaviyoSubscription

```dart
KlaviyoSubscription({
  required String listId,
  required KlaviyoSubscriptionChannels channels,
  String? customSource,
})

// Requests marketing consent on every identified channel
KlaviyoSubscription.allAvailableMarketing({
  required String listId,
  String? customSource,
})
```

#### KlaviyoSubscriptionChannels

```dart
KlaviyoSubscriptionChannels({
  Set<EmailConsent>? email,
  Set<MessagingConsent>? sms,
  Set<MessagingConsent>? whatsapp,
})
```

#### KlaviyoLocation

```dart
KlaviyoLocation({
  double? latitude,
  double? longitude,
  String? address1,
  String? address2,
  String? city,
  String? region,
  String? country,
  String? zip,
  String? timezone,
})
```

#### ProfileProperty

String constants for the standard profile attribute keys: `firstName`, `lastName`, `organization`, `title`, `image`, `address1`, `address2`, `city`, `country`, `region`, `zip`, `latitude`, `longitude` and `timezone`. See [Standard Profile Attributes](#standard-profile-attributes).

#### InAppFormConfig

```dart
// Default configuration (1 hour session timeout)
InAppFormConfig({
  Duration? sessionTimeoutDuration,
})

// Infinite session timeout (no timeout)
InAppFormConfig.infinite()
```

#### FormLifecycleEvent

Sealed class representing in-app form lifecycle events. Use Dart's pattern matching to handle each subtype exhaustively.

```dart
sealed class FormLifecycleEvent {
  final String formId;
  final String formName;
}

class FormShown extends FormLifecycleEvent { ... }
class FormDismissed extends FormLifecycleEvent { ... }
class FormCtaClicked extends FormLifecycleEvent {
  final String buttonLabel;
  final String deepLinkUrl;
}
```

### Enums

#### EventMetric

Predefined metrics:
- `EventMetric.openedApp`
- `EventMetric.viewedProduct`
- `EventMetric.addedToCart`
- `EventMetric.startedCheckout`

Custom metrics:
- `EventMetric.custom(String name)`

#### EmailConsent

`marketing` | `openTracking`

#### MessagingConsent

Applies to the SMS and WhatsApp channels.

`marketing` | `transactional`

### Exceptions

All SDK exceptions extend `KlaviyoException`:

| Exception | Description |
|-----------|-------------|
| `KlaviyoNotInitializedException` | SDK used before `initialize()` |
| `KlaviyoInvalidApiKeyException` | Invalid API key provided |
| `KlaviyoNetworkException` | Network request failed (includes `statusCode`, `responseBody`) |
| `KlaviyoProfileException` | Profile operation failed |
| `KlaviyoEventException` | Event tracking failed |
| `KlaviyoPushException` | Push notification operation failed |
| `KlaviyoFormException` | In-app forms operation failed |
| `KlaviyoInboxException` | Mobile Inbox operation failed (includes `reason`) |
| `KlaviyoConfigurationException` | Configuration error |
| `KlaviyoPermissionException` | Missing required permission |

## Troubleshooting

### Android

**Push opens not tracked** — This is automatic; no `MainActivity.kt` changes should be needed.
- If nothing fires at all (neither "Opened Push" in Klaviyo nor the Dart `push_notification_opened` stream), use `singleTop` or `singleTask` launch mode so `onNewIntent` fires for warm starts, and check intent delivery/SDK initialization.
- If "Opened Push" isn't showing up in Klaviyo specifically, check that `com.klaviyo.push.automatic_push_open_tracking` isn't set to `false` in your manifest (see [Android Setup](#android-setup)) — this only affects native backend tracking, not the Dart stream, which fires regardless.
- If "Opened Push" shows up in Klaviyo despite setting that flag to `false`, check for a leftover manual `Klaviyo.handlePush()` call in your own code from an older SDK version — it bypasses the flag entirely, since it's a separate call site outside the plugin's own gate.

**Push notifications not displaying** — If your app uses `firebase_messaging` or another FCM library, declare `KlaviyoFlutterPushService` in your app manifest (see [Using with firebase_messaging (or another FCM library)](#using-with-firebase_messaging-or-another-fcm-library)). Check Firebase setup (`google-services.json`, plugin applied in `build.gradle` or `build.gradle.kts`). On Android 13+, runtime notification permission is required. Test with Firebase Console first to rule out Klaviyo-specific issues.

**Push tokens not being set** — Ensure Firebase is initialized before calling `FirebaseMessaging.instance.getToken()`. Initialize the SDK before calling `setPushToken()`.

**Deep links not working** — Verify intent filters in `AndroidManifest.xml`. Test with `adb shell am start -W -a android.intent.action.VIEW -d "yourscheme://path" com.your.package`. For App Links, verify `assetlinks.json` is accessible.

**Build failures** — Ensure `minSdkVersion 23`+. Remove direct references to `com.klaviyo:klaviyo-android-sdk` from your gradle files (the plugin includes it automatically).

**Debug logging** — Add to `AndroidManifest.xml`:
```xml
<meta-data android:name="com.klaviyo.core.log_level" android:value="1" />
```
Logging can also be toggled off entirely at runtime with `setLoggingEnabled(false)` — see [SDK Logging](#sdk-logging).

### iOS

For iOS-specific troubleshooting, refer to the [iOS SDK documentation](https://github.com/klaviyo/klaviyo-swift-sdk#troubleshooting).

### Common Issues

**Events not in dashboard** — Wait 5-10 minutes for processing. Verify your API key and that a profile is set (email, phone, or external ID) before tracking events. Verify that your Klaviyo account is active.

**"Not initialized" errors** — Call `KlaviyoSDK().initialize()` in `main()` before `runApp()`, and ensure you `await` the call:
```dart
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await KlaviyoSDK().initialize(apiKey: 'YOUR_API_KEY');
  runApp(MyApp());
}
```

### Getting Help

- **Native SDK Docs:** [Android](https://github.com/klaviyo/klaviyo-android-sdk) | [iOS](https://github.com/klaviyo/klaviyo-swift-sdk)
- **Klaviyo Support:** [https://help.klaviyo.com/](https://help.klaviyo.com/)
- **Report Bugs:** [GitHub Issues](https://github.com/klaviyo/klaviyo-flutter-sdk/issues)

When reporting issues, include: SDK version, Flutter version, platform and OS version, steps to reproduce, relevant logs (with debug logging enabled), and code snippets.

## Contributing

1. Fork the repository
2. Create a feature branch
3. Make your changes
4. Add tests if applicable
5. Submit a pull request

## License

This project is licensed under the MIT License — see the [LICENSE](LICENSE) file for details.
