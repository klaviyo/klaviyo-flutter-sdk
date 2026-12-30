import 'dart:async';

/// A broadcast [StreamController] that buffers events arriving while no
/// listener is subscribed, then flushes them to the next subscriber once.
///
/// Events for which [holdKey] returns a non-null key take one buffer slot per
/// key: a newer event with the same key replaces the buffered one. All other
/// events are buffered in arrival order. When [maxBuffered] is set, the oldest
/// buffered events are dropped once the buffer exceeds it.
///
/// With [coalesce] set, at most one event is held while nothing is listening:
/// further adds are dropped until a listener flushes the buffer. Use it for
/// payload-free "something changed, re-read it" signals, where a burst
/// collapses into one notification with no loss of meaning.
class BufferedBroadcastStreamController<T> {
  /// Creates a controller with optional keyed buffering and a buffer limit.
  BufferedBroadcastStreamController({
    Object? Function(T event)? holdKey,
    int? maxBuffered,
    bool coalesce = false,
  })  : _holdKey = holdKey,
        _maxBuffered = maxBuffered,
        _coalesce = coalesce;

  final Object? Function(T event)? _holdKey;
  final int? _maxBuffered;

  /// Whether a burst of buffered events collapses into a single delivered one.
  final bool _coalesce;

  final _buffer = <T>[];
  late final StreamController<T> _controller = StreamController<T>.broadcast(
    onListen: _flush,
  );

  /// The broadcast stream of events.
  Stream<T> get stream => _controller.stream;

  /// Whether the stream has a listener.
  bool get hasListener => _controller.hasListener;

  /// Delivers [event] to listeners, or buffers it if there are none.
  void add(T event) {
    if (_controller.hasListener) {
      _controller.add(event);
      return;
    }
    if (_coalesce && _buffer.isNotEmpty) return;
    final key = _holdKey?.call(event);
    if (key != null) {
      _buffer.removeWhere((buffered) => _holdKey?.call(buffered) == key);
    }
    _buffer.add(event);
    final max = _maxBuffered;
    if (max != null && _buffer.length > max) {
      _buffer.removeRange(0, _buffer.length - max);
    }
  }

  /// Drops every buffered event that has a hold key.
  void clearHeld() {
    final holdKey = _holdKey;
    if (holdKey == null) return;
    _buffer.removeWhere((buffered) => holdKey(buffered) != null);
  }

  void _flush() {
    _buffer.forEach(_controller.add);
    _buffer.clear();
  }

  /// Drops the buffer and closes the stream.
  void close() {
    _buffer.clear();
    _controller.close();
  }
}
