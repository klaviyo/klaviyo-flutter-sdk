import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

/// Before the SDK is initialized there is no company to read, so the native
/// layers answer with empty results. Dart does not guard these calls, so this
/// file checks that each one reaches the platform channel instead of throwing.
/// It runs in its own isolate and never initializes, which is the pre-init state.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('klaviyo_sdk');

  final calls = <String>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'fetchInboxPage':
          return <String, dynamic>{'messages': <dynamic>[], 'nextCursor': null};
        case 'fetchInboxUnreadCount':
          return 0;
        case 'updateInboxMessageState':
          return false;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, null);
  });

  group('inbox API before initialize', () {
    test('fetchInboxPage returns an empty page', () async {
      expect(KlaviyoSDK().isInitialized, isFalse);

      final page = await KlaviyoSDK().fetchInboxPage();

      expect(page.messages, isEmpty);
      expect(page.nextCursor, isNull);
      expect(calls, ['fetchInboxPage']);
    });

    test('fetchInboxUnreadCount returns zero', () async {
      expect(await KlaviyoSDK().fetchInboxUnreadCount(), 0);
      expect(calls, ['fetchInboxUnreadCount']);
    });

    test('updateInboxMessageState reports the message as not found', () async {
      expect(
        await KlaviyoSDK()
            .updateInboxMessageState('msg-1', InboxMessageStateChange.read),
        isFalse,
      );
      expect(calls, ['updateInboxMessageState']);
    });
  });
}
