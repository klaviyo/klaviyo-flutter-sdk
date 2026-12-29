import 'inbox_action.dart';

// Helpers shared by the inbox models when they read a bridge map. Not exported.

/// Converts epoch milliseconds to a UTC [DateTime], or null.
///
/// Tolerant of representation: accepts an int or a whole-valued double, and
/// ignores anything else, including a value outside the range a [DateTime] can
/// represent. Callers decide whether null is acceptable.
DateTime? epochMillisToUtc(dynamic value) {
  final int? millis;
  if (value is int) {
    millis = value;
  } else if (value is double &&
      value.isFinite &&
      value == value.truncateToDouble()) {
    millis = value.toInt();
  } else {
    return null;
  }

  try {
    return DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
  } on ArgumentError {
    // RangeError is an ArgumentError, so this covers an out-of-range value as
    // well as any malformed input.
    return null;
  }
}

/// Converts a bridge map to `Map<String, String>`.
///
/// The native contract is already `Map<String, String>`; keys and values are
/// coerced through `toString()` so one unexpected scalar cannot drop a whole
/// page of messages.
Map<String, String> stringMapFromBridge(dynamic value) {
  if (value is! Map) return const {};
  return value.map(
    (key, entryValue) => MapEntry(key.toString(), entryValue.toString()),
  );
}

/// Converts the bridge action list, preserving its order.
List<InboxAction> actionListFromBridge(dynamic value) {
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((action) => InboxAction.fromMap(Map<String, dynamic>.from(action)))
      .toList(growable: false);
}
