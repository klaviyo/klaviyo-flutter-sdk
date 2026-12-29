import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';
import 'package:logging/logging.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('klaviyo_sdk');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final heard = <LogRecord>[];
  late StreamSubscription<LogRecord> subscription;

  void warn() => KlaviyoSDK().handleUniversalTrackingLink('');

  setUp(() {
    heard.clear();
    messenger.setMockMethodCallHandler(methodChannel, (call) async => null);
    hierarchicalLoggingEnabled = true;
    Logger('KlaviyoSDK').level = null;
    hierarchicalLoggingEnabled = false;
    Logger.root.level = Level.INFO;
    subscription = Logger.root.onRecord.listen(heard.add);
  });

  tearDown(() async {
    await subscription.cancel();
    await KlaviyoSDK().setLoggingEnabled(true);
    messenger.setMockMethodCallHandler(methodChannel, null);
    hierarchicalLoggingEnabled = false;
    Logger.root.level = Level.INFO;
  });

  group('the app-wide hierarchicalLoggingEnabled flag', () {
    test('stays off when the SDK is created and its logging is toggled',
        () async {
      KlaviyoSDK();
      await KlaviyoSDK().setLoggingEnabled(false);
      await KlaviyoSDK().setLoggingEnabled(true);

      expect(hierarchicalLoggingEnabled, isFalse);
    });

    test('stays on when the app turned it on', () async {
      hierarchicalLoggingEnabled = true;

      KlaviyoSDK();
      await KlaviyoSDK().setLoggingEnabled(false);
      await KlaviyoSDK().setLoggingEnabled(true);

      expect(hierarchicalLoggingEnabled, isTrue);
    });
  });

  group('setLoggingEnabled', () {
    test('silences records for app listeners and brings them back', () async {
      await KlaviyoSDK().setLoggingEnabled(false);
      warn();
      expect(heard, isEmpty);

      await KlaviyoSDK().setLoggingEnabled(true);
      warn();
      expect(heard.map((r) => r.loggerName), ['KlaviyoSDK']);
      expect(heard.single.level, Level.WARNING);
    });

    test('works when the app turned hierarchical logging on', () async {
      hierarchicalLoggingEnabled = true;

      await KlaviyoSDK().setLoggingEnabled(false);
      warn();
      expect(heard, isEmpty);

      await KlaviyoSDK().setLoggingEnabled(true);
      warn();
      expect(heard, hasLength(1));
    });

    test('never changes a level the app set on the KlaviyoSDK logger',
        () async {
      hierarchicalLoggingEnabled = true;
      Logger('KlaviyoSDK').level = Level.SEVERE;

      await KlaviyoSDK().setLoggingEnabled(false);
      await KlaviyoSDK().setLoggingEnabled(true);

      expect(Logger('KlaviyoSDK').level, Level.SEVERE);
    });
  });

  group('levels set by the app', () {
    test('a level on the KlaviyoSDK logger decides what is delivered', () {
      hierarchicalLoggingEnabled = true;
      Logger('KlaviyoSDK').level = Level.SEVERE;

      warn();
      expect(heard, isEmpty);

      Logger('KlaviyoSDK').level = Level.ALL;
      warn();
      expect(heard, hasLength(1));
    });

    test('the root level decides when hierarchical logging is off', () {
      Logger.root.level = Level.SEVERE;
      warn();
      expect(heard, isEmpty);

      Logger.root.level = Level.ALL;
      warn();
      expect(heard, hasLength(1));
    });

    test('the off switch wins over any level', () async {
      Logger.root.level = Level.ALL;

      await KlaviyoSDK().setLoggingEnabled(false);
      warn();

      expect(heard, isEmpty);
    });
  });
}
