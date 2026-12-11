import 'dart:collection';

import 'package:flutter/foundation.dart';

/// Kruhový buffer posledních řádků logu v paměti aplikace.
///
/// Na iPhonu z TestFlightu nejsou běžné logy bez Macu vidět, proto se vše,
/// co jde přes debugPrint, a všechny nezachycené chyby ukládají sem a zobrazí
/// se na debug obrazovce (Profil → dlouhé podržení nadpisu).
class AppLog {
  static const int _maxLines = 500;
  static final Queue<String> _lines = Queue<String>();

  static String? lastError;
  static DateTime? lastErrorAt;

  static List<String> get lines => List.unmodifiable(_lines);

  static void add(String message) {
    final now = DateTime.now();
    final time = '${_two(now.hour)}:${_two(now.minute)}:${_two(now.second)}';
    _lines.addLast('$time $message');
    while (_lines.length > _maxLines) {
      _lines.removeFirst();
    }
  }

  static void error(String message) {
    lastError = message;
    lastErrorAt = DateTime.now();
    add('CHYBA: $message');
  }

  static void clear() {
    _lines.clear();
    lastError = null;
    lastErrorAt = null;
  }

  /// Přesměruje debugPrint do bufferu a zachytí nezachycené chyby.
  /// Volat jednou na začátku main().
  static void install() {
    final originalDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) add(message);
      originalDebugPrint(message, wrapWidth: wrapWidth);
    };

    final originalOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      error(details.exceptionAsString());
      originalOnError?.call(details);
    };

    PlatformDispatcher.instance.onError = (exception, stack) {
      error('$exception');
      return false;
    };
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}
