/// The exception the Klaviyo SDK throws, and the error it adds to its streams.
///
/// [code] is `null` unless one of these applies:
/// - `PUSH_TOKEN_ERROR`: a push token registration failure, delivered as an
///   error on `KlaviyoSDK.onPushToken`.
/// - `INVALID_API_KEY`: `KlaviyoSDK.initialize` was called with an empty or
///   whitespace-only API key.
class KlaviyoException implements Exception {
  /// A description of what failed.
  final String message;

  /// A machine-readable error code, such as `PUSH_TOKEN_ERROR`, or `null`.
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
