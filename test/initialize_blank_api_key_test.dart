import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';
import 'package:klaviyo_flutter_sdk/src/services/klaviyo_native_wrapper.dart';
import 'package:logging/logging.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('klaviyo_sdk');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    messenger.setMockMethodCallHandler(methodChannel, (call) async {
      if (call.method != 'initialize') return null;
      final apiKey = (call.arguments as Map)['apiKey'] as String;
      return apiKey.trim().isNotEmpty;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(methodChannel, null));

  void expectInitialized(bool expected) {
    expect(KlaviyoSDK().isInitialized, expected);
    expect(KlaviyoNativeWrapper().isInitialized, expected);
  }

  test(
      'a blank key leaves isInitialized unchanged, before and after a good key',
      () async {
    final messages = <String>[];
    final subscription =
        Logger.root.onRecord.listen((record) => messages.add(record.message));
    addTearDown(subscription.cancel);
    const successMessage = 'Klaviyo SDK initialized successfully';

    for (final key in ['', ' \n\t']) {
      await KlaviyoSDK().initialize(apiKey: key);
      expectInitialized(false);
    }
    expect(messages, isNot(contains(successMessage)));
    await expectLater(
      KlaviyoSDK().setEmail('a@example.com'),
      throwsA(isA<KlaviyoException>()),
    );

    await KlaviyoSDK().initialize(apiKey: 'KEY');
    expectInitialized(true);
    expect(messages.where((m) => m == successMessage), hasLength(1));

    for (final key in ['', ' \n\t']) {
      await KlaviyoSDK().initialize(apiKey: key);
      expectInitialized(true);
    }
    expect(messages.where((m) => m == successMessage), hasLength(1));
  });
}
