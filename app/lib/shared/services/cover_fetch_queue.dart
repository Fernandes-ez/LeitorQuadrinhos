import 'dart:async';

/// Controla o limite de downloads simultâneos de capas para evitar saturar a rede.
class CoverFetchQueue {
  CoverFetchQueue._();

  static const int maxConcurrent = 6;
  static int _active = 0;
  static final List<Completer<void>> _waiters = [];

  static Future<T> run<T>(Future<T> Function() task) async {
    if (_active < maxConcurrent) {
      _active++;
    } else {
      final completer = Completer<void>();
      _waiters.add(completer);
      await completer.future;
    }

    try {
      return await task();
    } finally {
      if (_waiters.isNotEmpty) {
        _waiters.removeAt(0).complete();
      } else {
        _active = (_active - 1).clamp(0, maxConcurrent);
      }
    }
  }
}
