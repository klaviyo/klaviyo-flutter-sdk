import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';
import 'package:klaviyo_flutter_sdk/src/services/background_push_data.dart';
import 'package:klaviyo_flutter_sdk/src/services/klaviyo_native_wrapper.dart';
import 'package:klaviyo_flutter_sdk/src/utils/klaviyo_logger.dart';
import 'package:logging/logging.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('klaviyo_sdk');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final printed = <String?>[];
  final heard = <LogRecord>[];
  final originalDebugPrint = debugPrint;
  late Object? Function(MethodCall call) nativeReply;

  setUp(() {
    printed.clear();
    heard.clear();
    nativeReply = (_) => null;
    debugPrint = (message, {wrapWidth}) => printed.add(message);
    messenger.setMockMethodCallHandler(
      methodChannel,
      (call) async => nativeReply(call),
    );
    setKlaviyoLoggingEnabled(true);
  });

  tearDown(() {
    debugPrint = originalDebugPrint;
    messenger.setMockMethodCallHandler(methodChannel, null);
    resetBackgroundPushDataHandler();
    setKlaviyoLoggingEnabled(true);
  });

  group('console output', () {
    test('prints warnings and errors with the [Klaviyo] prefix', () {
      klaviyoLogger.warning('careful');
      klaviyoLogger.severe('broken');
      klaviyoLogger.shout('very broken');

      expect(printed, [
        '[Klaviyo] Warning: careful',
        '[Klaviyo] Error: broken',
        '[Klaviyo] Error: very broken',
      ]);
    });

    test('prints only the type of an error attached to a record', () {
      final subscription = Logger.root.onRecord.listen(heard.add);
      addTearDown(subscription.cancel);

      klaviyoLogger.warning('handler failed', StateError('secret'));

      expect(printed, ['[Klaviyo] Warning: handler failed: StateError']);
      expect(heard.single.error, isA<StateError>());
    });

    test('prints nothing below warning', () {
      klaviyoLogger.info('info');
      klaviyoLogger.config('config');
      klaviyoLogger.fine('fine');
      klaviyoLogger.finest('finest');

      expect(printed, isEmpty);
    });

    test('prints a warning raised by the public API', () {
      expect(KlaviyoSDK().handleUniversalTrackingLink(''), isFalse);

      expect(printed, [
        '[Klaviyo] Warning: [DeepLink SDK] Error: Empty tracking link provided',
      ]);
    });
  });

  group('one logger', () {
    test('every Logger named KlaviyoSDK is the shared logger', () {
      expect(identical(Logger('KlaviyoSDK'), klaviyoLogger), isTrue);
    });

    test('prints once however many SDK objects exist', () {
      for (var i = 0; i < 5; i++) {
        KlaviyoSDK();
        KlaviyoNativeWrapper();
      }

      klaviyoLogger.warning('once');

      expect(printed, ['[Klaviyo] Warning: once']);
    });

    test('prints once after the switch is toggled repeatedly', () async {
      for (var i = 0; i < 3; i++) {
        await KlaviyoSDK().setLoggingEnabled(false);
        await KlaviyoSDK().setLoggingEnabled(true);
      }

      klaviyoLogger.warning('once');

      expect(printed, ['[Klaviyo] Warning: once']);
    });
  });

  group('apps that listen to the logger', () {
    test('Logger.root listeners still get every record at info and above', () {
      final subscription = Logger.root.onRecord.listen(heard.add);
      addTearDown(subscription.cancel);

      klaviyoLogger.info('info');
      klaviyoLogger.warning('warning');
      klaviyoLogger.fine('fine');

      expect(heard.map((r) => r.message), ['info', 'warning']);
      expect(heard.every((r) => r.loggerName == 'KlaviyoSDK'), isTrue);
      expect(printed, ['[Klaviyo] Warning: warning']);
    });

    test('KlaviyoSDK logger listeners still get every record', () {
      final subscription = Logger('KlaviyoSDK').onRecord.listen(heard.add);
      addTearDown(subscription.cancel);

      klaviyoLogger.info('info');
      klaviyoLogger.severe('severe');

      expect(heard.map((r) => r.message), ['info', 'severe']);
      expect(printed, ['[Klaviyo] Error: severe']);
    });
  });

  group('setLoggingEnabled', () {
    test('false silences the console and listeners, true restores them',
        () async {
      final subscription = Logger.root.onRecord.listen(heard.add);
      addTearDown(subscription.cancel);

      await KlaviyoSDK().setLoggingEnabled(false);
      klaviyoLogger.info('info');
      klaviyoLogger.warning('warning');
      klaviyoLogger.severe('severe');
      expect(KlaviyoSDK().handleUniversalTrackingLink(''), isFalse);
      expect(printed, isEmpty);
      expect(heard, isEmpty);

      await KlaviyoSDK().setLoggingEnabled(true);
      klaviyoLogger.info('info');
      klaviyoLogger.warning('warning');
      expect(printed, ['[Klaviyo] Warning: warning']);
      expect(heard.map((r) => r.message), ['info', 'warning']);
    });

    test('works before initialize', () async {
      await KlaviyoSDK().setLoggingEnabled(false);

      klaviyoLogger.severe('severe');

      expect(KlaviyoSDK().isInitialized, isFalse);
      expect(printed, isEmpty);
    });

    test('stays as it was when the native call fails', () async {
      nativeReply = (_) => throw PlatformException(code: 'FAILED');

      await expectLater(
        KlaviyoSDK().setLoggingEnabled(false),
        throwsA(isA<KlaviyoException>()),
      );
      klaviyoLogger.warning('still on');

      expect(printed, ['[Klaviyo] Warning: still on']);
    });
  });

  group('background isolate', () {
    Future<Object?> pushWithNoHandler() async {
      try {
        return await handleBackgroundChannelCall(
          const MethodCall(handleBackgroundPushDataMethod, {'data': {}}),
        );
      } on PlatformException catch (e) {
        return e.code;
      }
    }

    test('prints its warnings', () async {
      nativeReply = (call) => call.method == 'isLoggingEnabled' ? true : null;

      expect(await pushWithNoHandler(), 'NO_HANDLER');

      expect(printed, [
        '[Klaviyo] Warning: Background push data received with no handler',
      ]);
    });

    test('follows the native switch when it is off', () async {
      nativeReply = (call) => call.method == 'isLoggingEnabled' ? false : null;

      expect(await pushWithNoHandler(), 'NO_HANDLER');

      expect(printed, isEmpty);
    });

    test('picks the switch back up when native turns it on again', () async {
      nativeReply = (call) => call.method == 'isLoggingEnabled' ? false : null;
      await pushWithNoHandler();
      nativeReply = (call) => call.method == 'isLoggingEnabled' ? true : null;
      await pushWithNoHandler();

      expect(printed, [
        '[Klaviyo] Warning: Background push data received with no handler',
      ]);
    });

    test('keeps printing when native cannot answer', () async {
      nativeReply = (call) => throw MissingPluginException();

      expect(await pushWithNoHandler(), 'NO_HANDLER');

      expect(printed, [
        '[Klaviyo] Warning: Background push data received with no handler',
      ]);
    });

    test('a handler error is printed once with its cause', () async {
      attachBackgroundPushDataHandler(_throwingHandler);

      final result = await handleBackgroundChannelCall(
        const MethodCall(handleBackgroundPushDataMethod, {'data': {}}),
      ).then<Object?>(
        (v) => v,
        onError: (Object e) => (e as PlatformException).code,
      );

      expect(result, 'HANDLER_ERROR');
      expect(printed, [
        '[Klaviyo] Warning: Background push data handler threw an error: '
            'StateError',
      ]);
    });
  });
}

@pragma('vm:entry-point')
Future<void> _throwingHandler(KlaviyoPushData data) async {
  throw StateError('boom');
}
