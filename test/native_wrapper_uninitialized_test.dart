import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('klaviyo_sdk');
  final log = <MethodCall>[];
  const nativeNames = {'createEvent': 'trackEvent'};

  setUp(() {
    log.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, (call) async {
      log.add(call);
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, null);
  });

  group('KlaviyoSDK before initialize', () {
    final sdk = KlaviyoSDK();
    final methods = <String, Future<Object?> Function()>{
      'setProfile': () => sdk.setProfile(KlaviyoProfile(email: 'a@b.com')),
      'setEmail': () => sdk.setEmail('a@b.com'),
      'setPhoneNumber': () => sdk.setPhoneNumber('+1'),
      'setExternalId': () => sdk.setExternalId('x'),
      'getEmail': sdk.getEmail,
      'getPhoneNumber': sdk.getPhoneNumber,
      'getExternalId': sdk.getExternalId,
      'setProfileProperties': () => sdk.setProfileProperties({'a': 1}),
      'createEvent': () => sdk.createEvent(KlaviyoEvent.custom(metric: 'X')),
      'createSubscription': () => sdk.createSubscription(
            const KlaviyoSubscription.allAvailableMarketing(listId: 'L'),
          ),
      'registerForPushNotifications': sdk.registerForPushNotifications,
      'setPushToken': () => sdk.setPushToken('t'),
      'getPushToken': sdk.getPushToken,
      'registerForInAppForms': sdk.registerForInAppForms,
      'unregisterFromInAppForms': sdk.unregisterFromInAppForms,
      'startFormsPreview': () => sdk.startFormsPreview('t'),
      'endFormsPreview': sdk.endFormsPreview,
      'registerAuthTokenProvider': () =>
          sdk.registerAuthTokenProvider(() async => 'jwt'),
      'unregisterAuthTokenProvider': sdk.unregisterAuthTokenProvider,
      'registerGeofencing': sdk.registerGeofencing,
      'unregisterGeofencing': sdk.unregisterGeofencing,
      'getCurrentGeofences': sdk.getCurrentGeofences,
      'resetProfile': sdk.resetProfile,
    };

    methods.forEach((name, call) {
      test('$name does not throw and calls native', () async {
        await call();
        expect(log.map((c) => c.method), [nativeNames[name] ?? name]);
        expect(sdk.isInitialized, isFalse);
      });
    });

    test('handleUniversalTrackingLink does not throw and forwards to native',
        () async {
      expect(sdk.handleUniversalTrackingLink('https://x.com/u/a'), isTrue);
      await pumpEventQueue();
      expect(
        log.where((c) => c.method == 'handleUniversalTrackingLink'),
        hasLength(1),
      );
    });

    test('getters report the uninitialized state', () {
      expect(sdk.isInitialized, isFalse);
    });
  });

  test('setBadgeCount calls native on iOS before initialize', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    KlaviyoSDK().setBadgeCount(1);
    await pumpEventQueue();
    expect(log.single.method, 'setBadgeCount');
  });
}
