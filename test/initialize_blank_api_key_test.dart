import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';
import 'package:logging/logging.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('klaviyo_sdk');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final nativeKeys = <String>[];
  final errors = <String>[];
  final printed = <String?>[];
  final originalDebugPrint = debugPrint;
  late StreamSubscription<LogRecord> logSubscription;

  setUp(() {
    nativeKeys.clear();
    errors.clear();
    printed.clear();
    debugPrint = (message, {wrapWidth}) => printed.add(message);
    KlaviyoSDK();
    logSubscription = Logger('KlaviyoSDK')
        .onRecord
        .where((record) => record.level >= Level.SEVERE)
        .listen((record) => errors.add(record.message));
    messenger.setMockMethodCallHandler(methodChannel, (call) async {
      if (call.method == 'initialize') {
        nativeKeys.add((call.arguments as Map)['apiKey'] as String);
      }
      return null;
    });
  });

  tearDown(() async {
    debugPrint = originalDebugPrint;
    await logSubscription.cancel();
    messenger.setMockMethodCallHandler(methodChannel, null);
  });

  const error = 'Ignored initialize because the API key is blank';

  test('a blank key changes nothing, before and after a good key', () async {
    for (final key in ['', ' \n\t']) {
      await KlaviyoSDK().initialize(apiKey: key);
      expect(KlaviyoSDK().isInitialized, isFalse);
    }
    expect(nativeKeys, isEmpty);
    expect(errors, [error, error]);

    await KlaviyoSDK().initialize(apiKey: ' KEY ');
    expect(KlaviyoSDK().isInitialized, isTrue);
    expect(nativeKeys, [' KEY ']);
    expect(errors, [error, error]);

    for (final key in ['', ' \n\t']) {
      await KlaviyoSDK().initialize(apiKey: key);
      expect(KlaviyoSDK().isInitialized, isTrue);
    }
    expect(nativeKeys, [' KEY ']);
    expect(errors, [error, error, error, error]);
    expect(printed, errors);
  });

  test('a blank key logs and prints nothing while SDK logging is disabled',
      () async {
    await KlaviyoSDK().setLoggingEnabled(false);
    addTearDown(() => KlaviyoSDK().setLoggingEnabled(true));

    await KlaviyoSDK().initialize(apiKey: '');

    expect(nativeKeys, isEmpty);
    expect(errors, isEmpty);
    expect(printed, isEmpty);
  });
}
