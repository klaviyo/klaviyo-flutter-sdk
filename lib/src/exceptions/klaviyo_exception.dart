/// The exception the Klaviyo SDK throws, and the error it adds to its streams.
///
/// When a native call fails, [code] is the code the Android or iOS plugin
/// sent and [originalError] is the `PlatformException` that carried it. [code]
/// is `null` when the failure did not come from a native error, such as the
/// SDK not being initialized.
///
/// The codes the plugins send:
/// - `INVALID_ARGUMENTS`: the native side rejected the call's arguments.
/// - `INVALID_TOKEN`: the push token was empty.
/// - `INVALID_TOKEN_FORMAT`: the push token was not a hex string (iOS).
/// - `INVALID_URL`: the URL was missing or malformed.
/// - `INIT_ERROR`, `PROFILE_ERROR`, `EMAIL_ERROR`, `PHONE_ERROR`,
///   `EXTERNAL_ID_ERROR`, `PROPERTIES_ERROR`, `TRACK_ERROR`,
///   `SUBSCRIPTION_ERROR`, `RESET_ERROR`, `AUTH_TOKEN_ERROR`,
///   `DEEP_LINK_ERROR`, `FORMS_ERROR` and `GEOFENCING_ERROR`: the native SDK
///   failed while doing what the name says.
/// - `FORMS_NOT_AVAILABLE` and `GEOFENCING_NOT_AVAILABLE`: the in-app forms
///   or location module is not in this build.
/// - `PUSH_TOKEN_ERROR`: a push token registration failure, delivered as an
///   error on `KlaviyoSDK.onPushToken` and not as a thrown exception.
///
/// Mobile Inbox failures are a [KlaviyoInboxException], whose [code] is one of
/// `INBOX_STORAGE_FAILURE`, `INBOX_INVALID_CURSOR` or `INBOX_UNAVAILABLE`.
class KlaviyoException implements Exception {
  /// A description of what failed.
  final String message;

  /// The native error code, such as `INVALID_TOKEN`, or `null` when the
  /// failure did not come from a native error.
  final String? code;

  /// The error that caused this exception, if any.
  final Object? originalError;

  /// The stack trace of [originalError], if any.
  final StackTrace? stackTrace;

  /// Creates an exception with [message] and an optional [code].
  const KlaviyoException(
    this.message, {
    this.code,
    this.originalError,
    this.stackTrace,
  });

  @override
  String toString() {
    return 'KlaviyoException: $message${code != null ? ' (Code: $code)' : ''}';
  }
}

/// Why a Mobile Inbox call failed.
///
/// Mirrors the native SDKs' inbox failures. [code] carries the platform error
/// code that produced this exception, so callers can branch on it, but
/// comparing [reason] is the portable way to handle a specific case.
enum KlaviyoInboxErrorReason {
  /// The on-device store could not complete the call.
  storageFailure,

  /// The cursor was malformed, or did not come from this inbox.
  invalidCursor,

  /// The inbox module is not available in this build.
  unavailable,

  /// The native layer reported some other failure.
  unknown,
}

/// Exception thrown when a Mobile Inbox operation fails.
///
/// Carries a [reason] so a caller can distinguish a recoverable problem (an
/// invalid cursor — restart paging from the first page) from one that is not
/// (the store failed).
class KlaviyoInboxException extends KlaviyoException {
  /// The mapped reason for the failure.
  final KlaviyoInboxErrorReason reason;

  /// Creates an exception with [message] and [reason].
  const KlaviyoInboxException(
    super.message, {
    required this.reason,
    super.code,
    super.originalError,
    super.stackTrace,
  });

  /// Maps a platform error code to an inbox exception.
  ///
  /// The native layers report `INBOX_STORAGE_FAILURE`, `INBOX_INVALID_CURSOR`
  /// and `INBOX_UNAVAILABLE`; anything else is [KlaviyoInboxErrorReason.unknown]
  /// and keeps its code so the original failure is not lost.
  factory KlaviyoInboxException.fromPlatformError({
    required String? code,
    required String? message,
    Object? originalError,
    StackTrace? stackTrace,
  }) {
    final reason = switch (code) {
      'INBOX_STORAGE_FAILURE' => KlaviyoInboxErrorReason.storageFailure,
      'INBOX_INVALID_CURSOR' => KlaviyoInboxErrorReason.invalidCursor,
      'INBOX_UNAVAILABLE' => KlaviyoInboxErrorReason.unavailable,
      _ => KlaviyoInboxErrorReason.unknown,
    };

    return KlaviyoInboxException(
      message ?? 'Mobile Inbox operation failed',
      reason: reason,
      code: code,
      originalError: originalError,
      stackTrace: stackTrace,
    );
  }

  @override
  String toString() {
    return 'KlaviyoInboxException: $message (Reason: ${reason.name}'
        '${code != null ? ', Code: $code' : ''})';
  }
}
