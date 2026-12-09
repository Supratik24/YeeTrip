import 'dart:developer' as developer;

/// Structured logger for recovered fallbacks and caught background errors.
abstract final class AppLogger {
  static void logError(
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    developer.log(
      message,
      name: 'YeeTrip',
      error: error,
      stackTrace: stackTrace,
      level: 900,
    );
  }
}
