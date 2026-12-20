import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'platform.dart';
import 'session_distance.dart';

/// Nalezená běžecká ExerciseSession, případně s identifikací aplikace,
/// která ji do Health Connect zapsala (kvůli filtrování vzdálenosti).
class RunningSession {
  final DateTime start;
  final DateTime end;
  final String? originPackage;

  const RunningSession({required this.start, required this.end, this.originPackage});
}

/// Zda má běh GPS trasu. Obsahuje jen počet bodů, ne souřadnice.
class RunRouteInfo {
  final String id;
  final DateTime start;
  final String originPackage;

  /// DATA, NO_DATA, CONSENT_REQUIRED (jen Android) nebo ERROR (jen iOS).
  final String status;
  final int pointCount;

  const RunRouteInfo({
    required this.id,
    required this.start,
    required this.originPackage,
    required this.status,
    required this.pointCount,
  });

  factory RunRouteInfo.fromMap(Map<dynamic, dynamic> map) => RunRouteInfo(
        id: map['id'] as String,
        start: DateTime.fromMillisecondsSinceEpoch(map['startMillis'] as int),
        originPackage: map['originPackage']?.toString() ?? '?',
        status: map['status'] as String,
        pointCount: map['pointCount'] as int,
      );

  bool get needsConsent => status == 'CONSENT_REQUIRED';

  String get description => switch (status) {
        'DATA' => 'trasa, $pointCount bodů',
        'CONSENT_REQUIRED' => 'trasa existuje, čeká na povolení',
        'NO_DATA' => 'bez trasy',
        _ => 'chyba čtení',
      };
}

class HealthHelper {
  static const MethodChannel _healthChannel = MethodChannel('team_run_challenge/health_connect');

  static bool get isSupported => !kIsWeb && (isAndroid || isIOS);

  static String get providerName => isIOS ? 'Apple Health' : 'Health Connect';

  static bool get isAppleHealth => !kIsWeb && isIOS;

  /// Návod, jak povolit přístup, když aplikace v Apple Health nic nenajde.
  /// iOS neprozrazuje, zda uživatel čtení odmítl, proto text pokrývá obě možnosti.
  static const String appleHealthPermissionHelp =
      'V Apple Health jsme nenašli žádný běžecký trénink za posledních 60 dní.\n\n'
      'Pokud jste při dotazu na přístup ke Zdraví nepovolili čtení, povolte ho takto:\n'
      '1. Otevřete aplikaci Zdraví.\n'
      '2. Klepněte na svůj profil vpravo nahoře.\n'
      '3. Vyberte Aplikace → Team Run Challenge.\n'
      '4. Zapněte Tréninky a Vzdálenost chůze a běhu.\n\n'
      'Poté aplikaci znovu otevřete.';

  /// Pouze iOS: true, pokud se aplikace na oprávnění ke Zdraví ještě neptala.
  static Future<bool> shouldRequestAuthorization() async {
    if (!isAppleHealth) return false;
    try {
      final status = await _healthChannel.invokeMethod<String>('getAuthorizationRequestStatus');
      debugPrint('HealthHelper: authorization request status=$status');
      return status == 'SHOULD_REQUEST';
    } catch (e) {
      debugPrint('HealthHelper: authorization request status failed: $e');
      return false;
    }
  }

  static Future<List<RunningSession>> loadRunningSessionsFromNative(DateTime start, DateTime end) async {
    if (!isSupported) return const <RunningSession>[];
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
    if (!isSupported) return 0.0;
    try {
      final response = await _healthChannel.invokeMethod<Map<dynamic, dynamic>>(
        'getDistanceForSession',
        {
          'startMillis': start.toUtc().millisecondsSinceEpoch,
          'endMillis': end.toUtc().millisecondsSinceEpoch,
          'originPackage': originPackage,
        },
      );
      // Android vrací jednotlivé záznamy, které se mohou překrývat; iOS rovnou vzdálenost běhu.
      final records = response?['records'] as List?;
      final meters = records == null
          ? (response?['meters'] as num?)?.toDouble() ?? 0.0
          : sessionDistanceMeters([for (final r in records) DistanceEntry.fromMap(r as Map)], start, end);
      debugPrint(
        'HealthHelper: getDistanceForSession meters=$meters '
        'used=${response?['usedRecordCount']}/${response?['totalRecordCount']}',
      );
      if (records != null && records.length > 1) {
        String time(Object? millis) =>
            DateTime.fromMillisecondsSinceEpoch(millis as int).toString().substring(11, 19);
        debugPrint('HealthHelper: záznamy vzdálenosti pro běh ${start.toLocal().toString().substring(0, 19)}: '
            '${records.take(20).map((r) => '${time(r['startMillis'])}–${time(r['endMillis'])} '
                '${(r['meters'] as num).round()} m').join(', ')}'
            '${records.length > 20 ? ', … celkem ${records.length}' : ''}');
      }
      return meters;
    } catch (e) {
      debugPrint('HealthHelper: getDistanceForSession failed: $e');
      return 0.0;
    }
  }

  static Future<List<RunRouteInfo>> loadRunRouteInfo(DateTime start, DateTime end) async {
    if (!isSupported) return const <RunRouteInfo>[];
    final items = await _healthChannel.invokeMethod<List<dynamic>>('getRunRouteInfo', {
      'startMillis': start.toUtc().millisecondsSinceEpoch,
      'endMillis': end.toUtc().millisecondsSinceEpoch,
    });
    return [for (final item in items ?? const []) RunRouteInfo.fromMap(item as Map)];
  }

  /// Systémový dialog pro čtení tras. Android se ptá na trasu konkrétního běhu
  /// ([sessionId]), iOS na všechny trasy najednou. Vrací počet bodů trasy,
  /// kterou uživatel na Androidu právě povolil; na iOS vždy 0.
  static Future<int> requestRouteAccess({String? sessionId}) async {
    if (!isSupported) return 0;
    return await _healthChannel.invokeMethod<int>('requestRouteAccess', {'sessionId': sessionId}) ?? 0;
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

  /// Pro debug obrazovku: surový stav žádosti o oprávnění (jen iOS).
  static Future<String> authorizationRequestStatus() async {
    if (!isAppleHealth) return 'jen iOS';
    try {
      return await _healthChannel.invokeMethod<String>('getAuthorizationRequestStatus') ?? 'null';
    } catch (e) {
      return 'chyba: $e';
    }
  }

  /// Pro debug obrazovku: řádky nativního logu z HealthKitBridge (jen iOS).
  static Future<List<String>> nativeLog() async {
    if (!isAppleHealth) return const <String>[];
    try {
      final lines = await _healthChannel.invokeMethod<List<dynamic>>('getNativeLog');
      return (lines ?? const []).map((line) => line.toString()).toList();
    } catch (e) {
      return ['Nativní log nelze načíst: $e'];
    }
  }
}
