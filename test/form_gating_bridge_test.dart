import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const codec = StandardMethodCodec();

  Future<bool> sendDisplayQuery(String formId) {
    final response = Completer<ByteData?>();
    final query = MethodCall(
      'formWillDisplay',
      {
        'formId': formId,
        'formName': 'Test form',
        'formType': 'POPUP',
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      'klaviyo_sdk',
      codec.encodeMethodCall(query),
      response.complete,
    );
    return response.future.then((data) => codec.decodeEnvelope(data!) as bool);
  }

  final calls = <MethodCall>[];

  setUpAll(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('klaviyo_sdk'),
      (call) async {
        calls.add(call);
        return null;
      },
    );
    messenger.setMockStreamHandler(
      const EventChannel('klaviyo_events'),
      MockStreamHandler.inline(
        onListen: (arguments, sink) => sink.success({
          'type': '_forms_listener_ready',
          'listenerEpoch': (arguments as Map?)?['listenerEpoch'],
        }),
      ),
    );
    await KlaviyoSDK().initialize(apiKey: 'test');
  });

  final sdk = KlaviyoSDK();

  test('legacy observation does not opt into gating', () async {
    calls.clear();
    final subscription = sdk.onFormLifecycleEvent.listen((_) {});
    try {
      final replies = <bool>[];
      final response = sendDisplayQuery('unobserved').then(replies.add);
      await pumpEventQueue();
      expect(replies, [true]);
      await response;
      expect(calls, isEmpty);
    } finally {
      await subscription.cancel();
    }
  });

  test('explicit gate returns its synchronous decision and can be removed',
      () async {
    calls.clear();
    final received = <String>[];
    await sdk.registerFormWillDisplayHandler((form) {
      received.add(form.formId);
      expect(form.formName, 'Test form');
      expect(form.formType, 'POPUP');
      return form.formId != 'blocked';
    });
    expect(calls.single.method, 'registerFormWillDisplayHandler');
    expect(await sendDisplayQuery('blocked'), isFalse);
    expect(await sendDisplayQuery('allowed'), isTrue);
    expect(received, ['blocked', 'allowed']);

    await sdk.unregisterFormWillDisplayHandler();
    expect(calls.last.method, 'unregisterFormWillDisplayHandler');
    expect(await sendDisplayQuery('blocked'), isTrue);
    expect(received, ['blocked', 'allowed']);
  });

  test('replacement takes effect and a throwing gate allows display', () async {
    await sdk.registerFormWillDisplayHandler((_) => false);
    await sdk.registerFormWillDisplayHandler((_) => throw StateError('test'));
    expect(await sendDisplayQuery('next'), isTrue);
    await sdk.unregisterFormWillDisplayHandler();
  });
}
