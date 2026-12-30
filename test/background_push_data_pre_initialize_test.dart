import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';
import 'package:klaviyo_flutter_sdk/src/services/background_push_data.dart';
import 'package:logging/logging.dart';

@pragma('vm:entry-point')
Future<void> _backgroundHandler(KlaviyoPushData data) async {}

@pragma('vm:entry-point')
Future<void> _callingHandler(KlaviyoPushData data) async {
  await KlaviyoSDK().setEmail('a@b.com');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('klaviyo_sdk');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final log = <MethodCall>[];

  setUp(() {
    log.clear();
    messenger.setMockMethodCallHandler(methodChannel, (call) async {
      log.add(call);
      return null;
    });
  });

  tearDown(() {
    resetBackgroundPushDataHandler();
    messenger.setMockMethodCallHandler(methodChannel, null);
  });

  test('onBackgroundPushData does not require initialize()', () async {
    expect(KlaviyoSDK().isInitialized, isFalse);
    await KlaviyoSDK.onBackgroundPushData(_backgroundHandler);
    expect(log.map((c) => c.method), ['registerBackgroundPushDataHandler']);
    expect(KlaviyoSDK().isInitialized, isFalse);
  });

  test('a background handler warns only when there is no saved API key',
      () async {
    final warnings = <String>[];
    KlaviyoSDK();
    final subscription = Logger('KlaviyoSDK')
        .onRecord
        .where((record) => record.level >= Level.WARNING)
        .listen((record) => warnings.add(record.message));
    addTearDown(subscription.cancel);
    await KlaviyoSDK.onBackgroundPushData(_callingHandler);

    await handleBackgroundChannelCall(
      const MethodCall('handleBackgroundPushData', {'data': {}}),
    );
    expect(warnings, [
      'setEmail was called before initialize, so the native SDK may ignore it.',
    ]);
    warnings.clear();
    log.clear();

    await handleBackgroundChannelCall(
      const MethodCall('handleBackgroundPushData', {
        'data': {},
        'apiKey': 'KEY',
      }),
    );
    expect(log.map((c) => c.method), ['initialize', 'setEmail']);
    expect(warnings, isEmpty);
  });
}
