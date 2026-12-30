import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';
import 'package:klaviyo_flutter_sdk/src/services/klaviyo_native_wrapper.dart';
import 'package:klaviyo_flutter_sdk/src/utils/native_failure.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('klaviyo_sdk');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void mockNative(Future<Object?> Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(methodChannel, handler);
  }

  setUpAll(() async {
    mockNative((_) async => null);
    await KlaviyoSDK().initialize(apiKey: 'KEY');
  });

  tearDown(() {
    mockNative((_) async => null);
  });

  tearDownAll(() {
    messenger.setMockMethodCallHandler(methodChannel, null);
  });

  Matcher exceptionWith({
    required String code,
    required String messageStartsWith,
  }) {
    return isA<KlaviyoException>()
        .having((e) => e.code, 'code', code)
        .having((e) => e.message, 'message', startsWith(messageStartsWith))
        .having(
          (e) => e.originalError,
          'originalError',
          isA<PlatformException>().having((e) => e.code, 'code', code),
        )
        .having((e) => e.stackTrace, 'stackTrace', isNotNull);
  }

  group('KlaviyoSDK', () {
    test('setPushToken surfaces INVALID_TOKEN', () async {
      mockNative((_) async {
        throw PlatformException(
          code: 'INVALID_TOKEN',
          message: 'Push token cannot be empty',
        );
      });

      await expectLater(
        KlaviyoSDK().setPushToken(''),
        throwsA(
          exceptionWith(
            code: 'INVALID_TOKEN',
            messageStartsWith: 'Failed to set push token: ',
          ),
        ),
      );
    });

    test('setPushToken surfaces INVALID_TOKEN_FORMAT', () async {
      mockNative((_) async {
        throw PlatformException(
          code: 'INVALID_TOKEN_FORMAT',
          message: 'Invalid token format',
        );
      });

      await expectLater(
        KlaviyoSDK().setPushToken('not-hex'),
        throwsA(
          exceptionWith(
            code: 'INVALID_TOKEN_FORMAT',
            messageStartsWith: 'Failed to set push token: ',
          ),
        ),
      );
    });

    test('keeps the original message text', () async {
      mockNative((_) async {
        throw PlatformException(code: 'EMAIL_ERROR', message: 'boom');
      });

      await expectLater(
        KlaviyoSDK().setEmail('a@b.com'),
        throwsA(
          isA<KlaviyoException>().having(
            (e) => e.message,
            'message',
            'Failed to set email: KlaviyoException: Failed to set email: '
                'PlatformException(EMAIL_ERROR, boom, null, null)',
          ),
        ),
      );
    });

    test('the wrapper message is the PlatformException text', () async {
      mockNative((_) async {
        throw PlatformException(code: 'FORMS_ERROR', message: 'boom');
      });

      await expectLater(
        KlaviyoNativeWrapper().startFormsPreview('token'),
        throwsA(
          isA<KlaviyoException>()
              .having(
                (e) => e.message,
                'message',
                'Failed to start the forms preview',
              )
              .having((e) => e.code, 'code', 'FORMS_ERROR'),
        ),
      );
      await expectLater(
        KlaviyoNativeWrapper().setEmail('a@b.com'),
        throwsA(
          isA<KlaviyoException>().having(
            (e) => e.message,
            'message',
            'Failed to set email: '
                'PlatformException(FORMS_ERROR, boom, null, null)',
          ),
        ),
      );
    });

    test('resetProfile surfaces the native code', () async {
      mockNative((_) async {
        throw PlatformException(code: 'RESET_ERROR', message: 'boom');
      });

      await expectLater(
        KlaviyoSDK().resetProfile(),
        throwsA(
          exceptionWith(
            code: 'RESET_ERROR',
            messageStartsWith: 'Failed to reset profile: ',
          ),
        ),
      );
    });

    test('a missing native method has no code', () async {
      mockNative((_) async {
        throw MissingPluginException('no setEmail');
      });

      await expectLater(
        KlaviyoSDK().setEmail('a@b.com'),
        throwsA(
          isA<KlaviyoException>().having((e) => e.code, 'code', isNull).having(
                (e) => e.originalError,
                'originalError',
                isA<MissingPluginException>(),
              ),
        ),
      );
    });

    test('registerAuthTokenProvider surfaces the native code', () async {
      mockNative((_) async {
        throw PlatformException(code: 'AUTH_TOKEN_ERROR', message: 'boom');
      });

      await expectLater(
        KlaviyoSDK().registerAuthTokenProvider(() async => 'jwt'),
        throwsA(
          exceptionWith(
            code: 'AUTH_TOKEN_ERROR',
            messageStartsWith: 'Failed to register auth token provider: ',
          ),
        ),
      );
      mockNative((_) async => null);
      await KlaviyoSDK().unregisterAuthTokenProvider();
    });

    test('inbox failures keep their reason and code', () async {
      mockNative((_) async {
        throw PlatformException(
          code: 'INBOX_INVALID_CURSOR',
          message: 'bad cursor',
        );
      });

      await expectLater(
        KlaviyoSDK().fetchInboxPage(),
        throwsA(
          isA<KlaviyoInboxException>()
              .having(
                (e) => e.reason,
                'reason',
                KlaviyoInboxErrorReason.invalidCursor,
              )
              .having((e) => e.code, 'code', 'INBOX_INVALID_CURSOR')
              .having(
                (e) => e.originalError,
                'originalError',
                isA<PlatformException>(),
              ),
        ),
      );
    });
  });

  group('KlaviyoNativeWrapper', () {
    final wrapper = KlaviyoNativeWrapper();

    final calls = <String, Future<Object?> Function()>{
      'initialize': () => wrapper.initialize(apiKey: 'KEY'),
      'setProfile': () => wrapper.setProfile(KlaviyoProfile()),
      'setEmail': () => wrapper.setEmail('a@b.com'),
      'setPhoneNumber': () => wrapper.setPhoneNumber('+15555550123'),
      'setExternalId': () => wrapper.setExternalId('id'),
      'getEmail': wrapper.getEmail,
      'getPhoneNumber': wrapper.getPhoneNumber,
      'getExternalId': wrapper.getExternalId,
      'setProfileProperties': () => wrapper.setProfileProperties({'a': 1}),
      'trackEvent': () => wrapper.trackEvent(
            KlaviyoEvent.custom(metric: 'm'),
          ),
      'createSubscription': () => wrapper.createSubscription(
            const KlaviyoSubscription.allAvailableMarketing(listId: 'ABC123'),
          ),
      'registerForPushNotifications': wrapper.registerForPushNotifications,
      'setPushToken': () => wrapper.setPushToken('abc'),
      'getPushToken': wrapper.getPushToken,
      'getInitialPushNotification': wrapper.getInitialPushNotification,
      'registerForInAppForms': wrapper.registerForInAppForms,
      'startFormsPreview': () => wrapper.startFormsPreview('token'),
      'endFormsPreview': wrapper.endFormsPreview,
      'unregisterFromInAppForms': wrapper.unregisterFromInAppForms,
      'registerAuthTokenProvider': wrapper.registerAuthTokenProvider,
      'unregisterAuthTokenProvider': wrapper.unregisterAuthTokenProvider,
      'respondToAuthTokenRequest': () =>
          wrapper.respondToAuthTokenRequest('id', jwt: 'jwt'),
      'registerGeofencing': wrapper.registerGeofencing,
      'unregisterGeofencing': wrapper.unregisterGeofencing,
      'getCurrentGeofences': wrapper.getCurrentGeofences,
      'resetProfile': wrapper.resetProfile,
      'setBadgeCount': () => wrapper.setBadgeCount(1),
      'setLoggingEnabled': () => wrapper.setLoggingEnabled(true),
      'isLoggingEnabled': wrapper.isLoggingEnabled,
      'registerBackgroundPushDataHandler': () =>
          wrapper.registerBackgroundPushDataHandler(
            dispatcherHandle: 1,
            handlerHandle: 2,
          ),
      'handleUniversalTrackingLink': () =>
          wrapper.handleUniversalTrackingLink('https://a.b'),
    };

    for (final entry in calls.entries) {
      test('${entry.key} carries the native code and original error', () async {
        mockNative((_) async {
          throw PlatformException(code: 'NATIVE_CODE', message: 'boom');
        });

        await expectLater(
          entry.value(),
          throwsA(
            isA<KlaviyoException>()
                .having((e) => e.code, 'code', 'NATIVE_CODE')
                .having(
                  (e) => e.originalError,
                  'originalError',
                  isA<PlatformException>(),
                )
                .having((e) => e.stackTrace, 'stackTrace', isNotNull),
          ),
        );
      });
    }
  });

  group('nativeFailure', () {
    test('an error that is not a PlatformException has no code', () {
      final error = StateError('not from native');

      final result = nativeFailure('outer', error, StackTrace.current);

      expect(result.code, isNull);
      expect(result.originalError, same(error));
      expect(result.message, 'outer: Bad state: not from native');
    });

    test('KlaviyoException keeps its code and original error', () {
      final inner = PlatformException(code: 'X');
      final wrapped = KlaviyoException(
        'inner',
        code: 'X',
        originalError: inner,
      );

      final result = nativeFailure('outer', wrapped, StackTrace.current);

      expect(result.code, 'X');
      expect(result.originalError, same(inner));
      expect(result.message, 'outer: KlaviyoException: inner');
    });

    test('includeCause false leaves the message as given', () {
      final result = nativeFailure(
        'outer',
        PlatformException(code: 'X'),
        StackTrace.current,
        includeCause: false,
      );

      expect(result.message, 'outer');
      expect(result.code, 'X');
    });
  });
}
