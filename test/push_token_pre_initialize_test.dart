import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('registerForPushNotifications before initialize delivers the push token',
      () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    var listenCount = 0;
    MockStreamHandlerEventSink? sink;
    messenger
      ..setMockMethodCallHandler(const MethodChannel('klaviyo_sdk'),
          (call) async {
        calls.add(call);
        return null;
      })
      ..setMockStreamHandler(
        const EventChannel('klaviyo_events'),
        MockStreamHandler.inline(
          onListen: (_, events) {
            listenCount++;
            sink = events;
          },
        ),
      );

    final tokens = <String>[];
    KlaviyoSDK().onPushToken.listen((token) => tokens.add(token.token));
    await KlaviyoSDK().registerForPushNotifications();
    await pumpEventQueue();
    expect(listenCount, 1);

    sink!.success({
      'type': 'push_token_received',
      'data': {'token': 'abc'},
    });
    await pumpEventQueue();
    expect(tokens, ['abc']);

    await KlaviyoSDK().initialize(apiKey: 'KEY');
    await pumpEventQueue();
    expect(listenCount, 1);
  });
}
