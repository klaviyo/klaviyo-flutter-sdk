import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('klaviyo_sdk');
  final initializeKeys = <String?>[];

  setUp(() {
    initializeKeys.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, (call) async {
      if (call.method == 'initialize') {
        initializeKeys.add((call.arguments as Map)['apiKey'] as String?);
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, null);
  });

  final invalidApiKey =
      isA<KlaviyoException>().having((e) => e.code, 'code', 'INVALID_API_KEY');

  test(
      'a blank first call throws, skips native and leaves the SDK uninitialized',
      () async {
    for (final key in ['', '   ', '\n\t ']) {
      await expectLater(
        KlaviyoSDK().initialize(apiKey: key),
        throwsA(invalidApiKey),
      );
    }
    expect(KlaviyoSDK().isInitialized, isFalse);
    expect(initializeKeys, isEmpty);

    await KlaviyoSDK().initialize(apiKey: 'GOOD_KEY');
    expect(KlaviyoSDK().isInitialized, isTrue);
    expect(initializeKeys, ['GOOD_KEY']);
  });

  test('a blank call after a good one keeps the SDK initialized', () async {
    await KlaviyoSDK().initialize(apiKey: 'GOOD_KEY');
    initializeKeys.clear();

    await expectLater(
      KlaviyoSDK().initialize(apiKey: ' '),
      throwsA(invalidApiKey),
    );
    expect(KlaviyoSDK().isInitialized, isTrue);
    expect(initializeKeys, isEmpty);
  });

  test('a valid key is passed to native unchanged', () async {
    await KlaviyoSDK().initialize(apiKey: ' ABC123 ');
    expect(initializeKeys, [' ABC123 ']);
  });
}
