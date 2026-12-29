import 'package:flutter/foundation.dart' show debugPrint;
import 'package:logging/logging.dart';

/// The `KlaviyoSDK` logger. Every Dart log in this package goes through it.
///
/// The first use in an isolate creates the logger at [Level.INFO] and prints
/// warnings and errors to the console as `[Klaviyo] <Level>: <message>`, in
/// debug and release, with only the type of an attached error. Listeners get
/// the whole record. Each isolate has its own copy of this state.
final Logger klaviyoLogger = _createLogger();

const Level _enabledLevel = Level.INFO;

/// Turns the Dart-side SDK logs on or off for the current isolate.
void setKlaviyoLoggingEnabled(bool enabled) {
  klaviyoLogger.level = enabled ? _enabledLevel : Level.OFF;
}

Logger _createLogger() {
  hierarchicalLoggingEnabled = true;
  final logger = Logger('KlaviyoSDK')..level = _enabledLevel;
  logger.onRecord.listen(_printToConsole);
  return logger;
}

void _printToConsole(LogRecord record) {
  if (record.level < Level.WARNING) return;
  final label = record.level >= Level.SEVERE ? 'Error' : 'Warning';
  final errorType = record.error?.runtimeType;
  debugPrint(
    '[Klaviyo] $label: ${record.message}'
    '${errorType == null ? '' : ': $errorType'}',
  );
}
