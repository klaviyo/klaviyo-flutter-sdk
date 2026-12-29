import 'package:flutter/services.dart';
import '../exceptions/klaviyo_exception.dart';

/// Builds the [KlaviyoException] for a failed native call.
///
/// A [PlatformException] contributes its `code`. A [KlaviyoException] that an
/// inner layer already built keeps its `code` and `originalError`. Any other
/// error leaves `code` null. [message] is used as given.
KlaviyoException nativeFailure(
  String message,
  Object error,
  StackTrace stackTrace,
) {
  if (error is KlaviyoException) {
    return KlaviyoException(
      message,
      code: error.code,
      originalError: error.originalError ?? error,
      stackTrace: error.stackTrace ?? stackTrace,
    );
  }
  return KlaviyoException(
    message,
    code: error is PlatformException ? error.code : null,
    originalError: error,
    stackTrace: stackTrace,
  );
}
