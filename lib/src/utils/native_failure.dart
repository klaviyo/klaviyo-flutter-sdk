import 'package:flutter/services.dart';
import '../exceptions/klaviyo_exception.dart';

/// Builds the [KlaviyoException] for a failed native call.
///
/// The message is [message], followed by `: ` and a description of [error]
/// unless [includeCause] is false. A [KlaviyoException] built by an inner
/// layer is described by its message alone, without its code.
///
/// A [PlatformException] contributes its `code`. A [KlaviyoException] that an
/// inner layer already built keeps its `code` and `originalError`. Any other
/// error leaves `code` null.
KlaviyoException nativeFailure(
  String message,
  Object error,
  StackTrace stackTrace, {
  bool includeCause = true,
}) {
  final cause = error is KlaviyoException
      ? 'KlaviyoException: ${error.message}'
      : '$error';
  final text = includeCause ? '$message: $cause' : message;
  if (error is KlaviyoException) {
    return KlaviyoException(
      text,
      code: error.code,
      originalError: error.originalError ?? error,
      stackTrace: error.stackTrace ?? stackTrace,
    );
  }
  return KlaviyoException(
    text,
    code: error is PlatformException ? error.code : null,
    originalError: error,
    stackTrace: stackTrace,
  );
}
