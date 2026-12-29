import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

/// Writes the SDK's Dart logs to the `KlaviyoSDK` logger, unless
/// [isEnabled] is false.
///
/// It never changes the logger's level or `hierarchicalLoggingEnabled`.
@internal
final class KlaviyoLog {
  KlaviyoLog._();

  final Logger _logger = Logger('KlaviyoSDK');

  /// Whether records reach the `KlaviyoSDK` logger. Set by
  /// `KlaviyoSDK.setLoggingEnabled`.
  bool isEnabled = true;

  /// Logs at [Level.FINE].
  void fine(String message) => _log(Level.FINE, message);

  /// Logs at [Level.INFO].
  void info(String message) => _log(Level.INFO, message);

  /// Logs at [Level.WARNING].
  void warning(String message, [Object? error, StackTrace? stackTrace]) =>
      _log(Level.WARNING, message, error, stackTrace);

  /// Logs at [Level.SEVERE].
  void severe(String message, [Object? error, StackTrace? stackTrace]) =>
      _log(Level.SEVERE, message, error, stackTrace);

  void _log(
    Level level,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    if (isEnabled) _logger.log(level, message, error, stackTrace);
  }
}

/// The logger every Dart log in this package goes through.
@internal
final KlaviyoLog klaviyoLog = KlaviyoLog._();
