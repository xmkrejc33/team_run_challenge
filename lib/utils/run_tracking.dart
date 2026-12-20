import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import 'health_helper.dart';
import 'platform.dart';
import 'route_track.dart';

/// Souhrn jednoho záznamu trasy uloženého v telefonu. Souřadnice neobsahuje.
class RunRecording {
  /// Název souboru v telefonu.
  final String id;
  final DateTime start;
  final DateTime end;
  final int pointCount;
  final double meters;
  final Duration longestGap;
  final bool inProgress;

  const RunRecording({
    required this.id,
    required this.start,
    required this.end,
    required this.pointCount,
    required this.meters,
    required this.longestGap,
    this.inProgress = false,
  });

  factory RunRecording.fromMap(Map<dynamic, dynamic> map) => RunRecording(
        id: map['id'] as String,
        start: DateTime.fromMillisecondsSinceEpoch(map['startMillis'] as int),
        end: DateTime.fromMillisecondsSinceEpoch(map['endMillis'] as int),
        pointCount: map['pointCount'] as int,
        meters: (map['meters'] as num).toDouble(),
        longestGap: Duration(milliseconds: map['longestGapMillis'] as int),
        inProgress: map['inProgress'] as bool,
      );

  /// Běh, se kterým se záznam časově nejvíc překrývá, nebo null.
  RunningSession? matchingSession(Iterable<RunningSession> sessions) {
    RunningSession? best;
    var bestOverlap = Duration.zero;
    for (final session in sessions) {
      final from = session.start.isAfter(start) ? session.start : start;
      final to = session.end.isBefore(end) ? session.end : end;
      final overlap = to.difference(from);
      if (overlap > bestOverlap) {
        best = session;
        bestOverlap = overlap;
      }
    }
    return best;
  }

  String describe(Iterable<RunningSession> sessions) {
    final summary = '${start.toString().substring(0, 19)} – ${end.toString().substring(11, 19)}: '
        '${(meters / 1000).toStringAsFixed(2)} km, $pointCount bodů, '
        'nejdelší výpadek ${longestGap.inSeconds} s';
    if (inProgress) return '$summary, právě se nahrává';
    final session = matchingSession(sessions);
    if (session == null) return '$summary, bez běhu v ${HealthHelper.providerName}';
    final missingStart = start.difference(session.start).inSeconds;
    final missingEnd = session.end.difference(end).inSeconds;
    return '$summary, patří k běhu ${session.start.toString().substring(11, 19)} '
        '(na začátku chybí ${missingStart > 0 ? missingStart : 0} s, '
        'na konci ${missingEnd > 0 ? missingEnd : 0} s)';
  }
}

class RunTrackingStatus {
  final bool supported;
  final bool enabled;
  final bool recording;
  final bool preciseLocation;
  final bool backgroundLocation;
  final bool activityRecognition;
  final bool batteryUnrestricted;

  /// Telefon má vlastní nastavení automatického spouštění, jehož stav nejde přečíst.
  final bool autostartSetting;
  final List<RunRecording> recordings;
  final List<String> log;

  RunTrackingStatus.fromMap(Map<dynamic, dynamic> map)
      : supported = map['supported'] as bool,
        enabled = map['enabled'] as bool,
        recording = map['recording'] as bool,
        preciseLocation = map['preciseLocation'] as bool,
        backgroundLocation = map['backgroundLocation'] as bool,
        activityRecognition = map['activityRecognition'] as bool,
        batteryUnrestricted = map['batteryUnrestricted'] as bool,
        autostartSetting = map['autostartSetting'] as bool,
        recordings = [for (final item in map['recordings'] as List) RunRecording.fromMap(item as Map)],
        log = (map['log'] as List).cast<String>();

  /// Co je potřeba ještě povolit, aby záznam fungoval spolehlivě.
  List<String> get missing => [
        if (!preciseLocation) 'přesná poloha',
        if (!backgroundLocation) 'poloha „Povolit vždy“',
        if (!activityRecognition) 'fyzická aktivita',
        if (!batteryUnrestricted) 'baterie „Bez omezení“',
      ];
}

/// Zkušební automatický záznam trasy (jen Android). Vše zůstává v telefonu.
class RunTracking {
  static const MethodChannel _channel = MethodChannel('team_run_challenge/run_tracking');

  static bool get isSupported => HealthHelper.isSupported && isAndroid;

  static Future<RunTrackingStatus> status() async =>
      RunTrackingStatus.fromMap((await _channel.invokeMethod<Map<dynamic, dynamic>>('status'))!);

  static Future<void> enable() => _channel.invokeMethod<void>('enable');
  static Future<void> disable() => _channel.invokeMethod<void>('disable');
  static Future<void> startManual() => _channel.invokeMethod<void>('startManual');
  static Future<void> stopRecording() => _channel.invokeMethod<void>('stopRecording');
  static Future<void> deleteRecordings() => _channel.invokeMethod<void>('deleteRecordings');
  /// Body záznamu pro zobrazení na mapě. Řádek = čas, šířka, délka, přesnost.
  static Future<List<RoutePoint>> recordingPoints(RunRecording recording) async =>
      parsePoints(await _channel.invokeMethod<String>('readRecording', {'id': recording.id}) ?? '');

  static List<RoutePoint> parsePoints(String csv) {
    final points = <RoutePoint>[];
    for (final line in csv.split('\n')) {
      // Poslední řádek může být po násilném ukončení aplikace neúplný.
      final values = line.split(',').map((v) => double.tryParse(v.trim())).nonNulls.toList();
      if (values.length != 4 || values[1].abs() > 90 || values[2].abs() > 180) continue;
      points.add(RoutePoint(
        DateTime.fromMillisecondsSinceEpoch(values[0].toInt()),
        LatLng(values[1], values[2]),
        values[3],
      ));
    }
    return points;
  }

  static Future<void> openAppSettings() => _channel.invokeMethod<void>('openAppSettings');
  static Future<void> openAutostartSettings() => _channel.invokeMethod<void>('openAutostartSettings');

  /// Jestli systém aplikaci po posledním restartu nebo aktualizaci sám nespustil.
  static Future<bool> autostartMissed() async =>
      await _channel.invokeMethod<bool>('autostartMissed') ?? false;
  static Future<void> acknowledgeAutostart() => _channel.invokeMethod<void>('acknowledgeAutostart');

  /// Běhy, se kterými se záznamy porovnávají. Chyba čtení výpis záznamů neblokuje.
  static Future<List<RunningSession>> recentSessions() async {
    final now = DateTime.now();
    try {
      return await HealthHelper.loadRunningSessionsFromNative(now.subtract(const Duration(days: 60)), now);
    } on PlatformException {
      return const [];
    }
  }

  /// Text pro „Kopírovat vše“ v diagnostice. Bez souřadnic.
  static Future<String> report() async {
    if (!isSupported) return '';
    try {
      final current = await status();
      final sessions = await recentSessions();
      return [
        '\n\n--- Automatický záznam trasy ---',
        'Zapnuto: ${current.enabled ? 'ano' : 'ne'}',
        'Chybí povolit: ${current.missing.isEmpty ? 'nic' : current.missing.join(', ')}',
        ...current.recordings.map((r) => r.describe(sessions)),
        ...current.log,
        '',
      ].join('\n');
    } on PlatformException catch (e) {
      return '\nAutomatický záznam trasy: chyba ${e.message}\n';
    }
  }
}
