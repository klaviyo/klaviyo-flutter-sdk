import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('registerAuthTokenProvider before initialize answers a token request',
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

    await KlaviyoSDK().registerAuthTokenProvider(() async => 'a.b.c');
    await pumpEventQueue();
    expect(listenCount, 1);

    sink!.success({
      'type': 'auth_token_requested',
      'data': {'id': 'request-1'},
    });
    await pumpEventQueue();
    final response =
        calls.singleWhere((c) => c.method == 'respondToAuthTokenRequest');
    expect(response.arguments['id'], 'request-1');
    expect(response.arguments['jwt'], 'a.b.c');

    await KlaviyoSDK().initialize(apiKey: 'KEY');
    await pumpEventQueue();
    expect(listenCount, 1);
  });
}
