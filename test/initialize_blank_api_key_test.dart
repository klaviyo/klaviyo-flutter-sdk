import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('klaviyo_sdk');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final nativeKeys = <String>[];
  final printed = <String?>[];
  final originalDebugPrint = debugPrint;

  setUp(() {
    nativeKeys.clear();
    printed.clear();
    debugPrint = (message, {wrapWidth}) => printed.add(message);
    messenger.setMockMethodCallHandler(methodChannel, (call) async {
      if (call.method == 'initialize') {
        nativeKeys.add((call.arguments as Map)['apiKey'] as String);
      }
      return null;
    });
  });

  tearDown(() {
    debugPrint = originalDebugPrint;
    messenger.setMockMethodCallHandler(methodChannel, null);
  });

  const error =
      '[Klaviyo] Error: Ignored initialize because the API key is blank';

  test('a blank key changes nothing, before and after a good key', () async {
    for (final key in ['', ' \n\t']) {
      await KlaviyoSDK().initialize(apiKey: key);
      expect(KlaviyoSDK().isInitialized, isFalse);
    }
    expect(nativeKeys, isEmpty);
    expect(printed, [error, error]);

    await KlaviyoSDK().initialize(apiKey: ' KEY ');
    expect(KlaviyoSDK().isInitialized, isTrue);
    expect(nativeKeys, [' KEY ']);
    expect(printed, [error, error]);

    for (final key in ['', ' \n\t']) {
      await KlaviyoSDK().initialize(apiKey: key);
      expect(KlaviyoSDK().isInitialized, isTrue);
    }
    expect(nativeKeys, [' KEY ']);
    expect(printed, [error, error, error, error]);
  });

  test('a blank key logs nothing while SDK logging is disabled', () async {
    await KlaviyoSDK().setLoggingEnabled(false);
    addTearDown(() => KlaviyoSDK().setLoggingEnabled(true));

    await KlaviyoSDK().initialize(apiKey: '');

    expect(nativeKeys, isEmpty);
    expect(printed, isEmpty);
  });
}
