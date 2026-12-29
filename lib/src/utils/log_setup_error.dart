import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:logging/logging.dart';

final Logger _logger = Logger('KlaviyoSDK');

/// Logs [message] as a severe error and, in debug builds, also prints it to the
/// console. Prints nothing when SDK logging is off.
///
/// Only for mistakes in how the app sets up the SDK.
void logSetupError(String message) {
  _logger.severe(message);
  if (kDebugMode && _logger.isLoggable(Level.SEVERE)) {
    debugPrint(message);
  }
}
