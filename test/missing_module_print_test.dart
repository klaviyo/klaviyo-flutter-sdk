import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('klaviyo_sdk');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final sdk = KlaviyoSDK();
  final originalDebugPrint = debugPrint;
  late List<String?> printed;
  late bool loggingEnabled;
  late String errorCode;

  final calls = <String, (String, Future<void> Function())>{
    'registerForInAppForms': ('FORMS_NOT_AVAILABLE', sdk.registerForInAppForms),
    'startFormsPreview': (
      'FORMS_NOT_AVAILABLE',
      () => sdk.startFormsPreview('token'),
    ),
    'handleFormsPreviewLink': (
      'FORMS_NOT_AVAILABLE',
      () => sdk.handleFormsPreviewLink(
            Uri.parse('app://home?klaviyo-forms-preview=token'),
          ),
    ),
    'endFormsPreview': ('FORMS_NOT_AVAILABLE', sdk.endFormsPreview),
    'unregisterFromInAppForms': (
      'FORMS_NOT_AVAILABLE',
      sdk.unregisterFromInAppForms,
    ),
    'registerGeofencing': ('GEOFENCING_NOT_AVAILABLE', sdk.registerGeofencing),
    'unregisterGeofencing': (
      'GEOFENCING_NOT_AVAILABLE',
      sdk.unregisterGeofencing,
    ),
    'getCurrentGeofences': (
      'GEOFENCING_NOT_AVAILABLE',
      sdk.getCurrentGeofences,
    ),
  };

  setUp(() async {
    printed = [];
    loggingEnabled = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isLoggingEnabled') return loggingEnabled;
      if (calls.containsKey(call.method)) {
        throw PlatformException(code: errorCode, message: 'How to fix it');
      }
      return null;
    });
    messenger.setMockStreamHandler(
      const EventChannel('klaviyo_events'),
      MockStreamHandler.inline(onListen: (_, __) {}),
    );
    if (!sdk.isInitialized) await sdk.initialize(apiKey: 'test');
    debugPrint = (message, {wrapWidth}) => printed.add(message);
  });

  tearDown(() {
    debugPrint = originalDebugPrint;
    messenger.setMockMethodCallHandler(channel, null);
  });

  for (final MapEntry(key: method, value: (code, call)) in calls.entries) {
    test('$method prints a missing-module error once', () async {
      errorCode = code;
      await call();
      expect(printed, ['Klaviyo: How to fix it']);
    });

    test('$method prints nothing while logging is off', () async {
      errorCode = code;
      loggingEnabled = false;
      await call();
      expect(printed, isEmpty);
    });

    test('$method prints nothing for other errors', () async {
      errorCode = 'OTHER';
      await call();
      expect(printed, isEmpty);
    });
  }
}
