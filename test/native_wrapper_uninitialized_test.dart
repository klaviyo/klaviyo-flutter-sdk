import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';
import 'package:logging/logging.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('klaviyo_sdk');
  final log = <MethodCall>[];
  const nativeNames = {
    'createEvent': 'trackEvent',
    'setProfileAttribute': 'setProfileProperties',
  };
  const silent = {
    'registerForPushNotifications',
    'registerAuthTokenProvider',
    'unregisterAuthTokenProvider',
    'startFormsPreview',
    'endFormsPreview',
    'unregisterFromInAppForms',
  };
  final warnings = <String>[];
  late StreamSubscription<LogRecord> logSubscription;

  String warningFor(String method) =>
      '$method was called before initialize, so the native SDK may ignore it.';

  setUp(() {
    log.clear();
    warnings.clear();
    KlaviyoSDK();
    logSubscription = Logger('KlaviyoSDK')
        .onRecord
        .where((record) => record.message.contains('before initialize'))
        .listen((record) => warnings.add(record.message));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, (call) async {
      log.add(call);
      return null;
    });
  });

  tearDown(() async {
    await logSubscription.cancel();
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
      'setProfileAttribute': () => sdk.setProfileAttribute('a', 1),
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
      final warns = !silent.contains(name);
      test('$name calls native and ${warns ? 'warns' : 'does not warn'}',
          () async {
        await call();
        expect(log.map((c) => c.method), [nativeNames[name] ?? name]);
        expect(warnings, [if (warns) warningFor(name)]);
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
      expect(warnings, isEmpty);
    });

    test('warns after a blank key', () async {
      await sdk.initialize(apiKey: ' ');
      await sdk.setEmail('a@b.com');
      expect(warnings, [warningFor('setEmail')]);
      expect(log.map((c) => c.method), ['setEmail']);
    });

    test('does not warn while SDK logging is disabled', () async {
      await sdk.setLoggingEnabled(false);
      addTearDown(() => sdk.setLoggingEnabled(true));
      await sdk.setEmail('a@b.com');
      expect(warnings, isEmpty);
      expect(log.map((c) => c.method), contains('setEmail'));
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
    expect(warnings, isEmpty);
  });

  test('nothing warns after initialize', () async {
    await KlaviyoSDK().initialize(apiKey: 'KEY');
    await KlaviyoSDK().setEmail('a@b.com');
    await KlaviyoSDK().setProfileAttribute('a', 1);
    await KlaviyoSDK().registerGeofencing();
    expect(warnings, isEmpty);
  });
}
