import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'platform.dart';

/// Nalezená běžecká ExerciseSession, případně s identifikací aplikace,
/// která ji do Health Connect zapsala (kvůli filtrování vzdálenosti).
class RunningSession {
  final DateTime start;
  final DateTime end;
  final String? originPackage;

  const RunningSession({required this.start, required this.end, this.originPackage});
}

class HealthHelper {
  static const MethodChannel _healthChannel = MethodChannel('team_run_challenge/health_connect');

  static bool get isSupported => !kIsWeb && isAndroid;

  static String get providerName => 'Health Connect';

  static Future<List<RunningSession>> loadRunningSessionsFromNative(DateTime start, DateTime end) async {
    if (!isAndroid) return const <RunningSession>[];
    debugPrint('HealthHelper: loadRunningSessionsFromNative start=${start.toIso8601String()} end=${end.toIso8601String()}');
    final response = await _healthChannel.invokeMethod<Map<dynamic, dynamic>>(
      'getRunningSessionsInRange',
      {
        'startMillis': start.toUtc().millisecondsSinceEpoch,
        'endMillis': end.toUtc().millisecondsSinceEpoch,
      },
    );
    final sessionItems = (response?['runningSessions'] as List?) ?? const [];
    final sessions = <RunningSession>[];
    for (final item in sessionItems) {
      if (item is! Map) continue;
      final startMs = item['startMillis'] as int?;
      final endMs = item['endMillis'] as int?;
      if (startMs == null || endMs == null) continue;
      sessions.add(RunningSession(
        start: DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true).toLocal(),
        end: DateTime.fromMillisecondsSinceEpoch(endMs, isUtc: true).toLocal(),
        originPackage: item['originPackage']?.toString(),
      ));
    }
    debugPrint('HealthHelper: native running sessions count=${sessions.length} raw=${sessionItems.length}');
    return sessions;
  }

  /// Vzdálenost pro jednu ExerciseSession čtená přímo nativně a omezená na
  /// aplikaci, která session zapsala - zamezuje dvojímu součtu z více zdrojů
  /// (např. telefon i hodinky zapisující distance pro stejný běh).
  static Future<double> loadSessionDistanceMetersNative({
    required DateTime start,
    required DateTime end,
    String? originPackage,
  }) async {
    if (!isAndroid) return 0.0;
    try {
      final response = await _healthChannel.invokeMethod<Map<dynamic, dynamic>>(
        'getDistanceForSession',
        {
          'startMillis': start.toUtc().millisecondsSinceEpoch,
          'endMillis': end.toUtc().millisecondsSinceEpoch,
          'originPackage': originPackage,
        },
      );
      final meters = (response?['meters'] as num?)?.toDouble() ?? 0.0;
      debugPrint(
        'HealthHelper: getDistanceForSession meters=$meters '
        'used=${response?['usedRecordCount']}/${response?['totalRecordCount']}',
      );
      return meters;
    } catch (e) {
      debugPrint('HealthHelper: getDistanceForSession failed: $e');
      return 0.0;
    }
  }

  static Future<bool> checkHealthConnectAvailability() async {
    if (!isSupported) return false;
    try {
      final status = await _healthChannel.invokeMethod<String>('checkHealthConnectAvailability');
      debugPrint('HealthHelper: availability status=$status');
      if (status == null) return false;
      return status == 'AVAILABLE' || status == 'UPDATE_REQUIRED';
    } catch (e) {
      debugPrint('HealthHelper: availability check failed: $e');
      return false;
    }
  }

  static Future<bool> requestDistanceAccess() async {
    if (!isSupported) return false;
    try {
      final bool hasNative = await _healthChannel.invokeMethod<bool>('requestDistanceAccess') ?? false;
      debugPrint('HealthHelper: native permission result=$hasNative');
      return hasNative;
    } catch (e) {
      debugPrint('HealthHelper: native permission request threw: $e');
      return false;
    }
  }
}
