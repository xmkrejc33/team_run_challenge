import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:team_run_challenge/screens/route_map_screen.dart';
import 'package:team_run_challenge/utils/health_helper.dart';
import 'package:team_run_challenge/utils/run_tracking.dart';

void main() {
  const channel = MethodChannel('team_run_challenge/run_tracking');
  final base = DateTime(2026, 1, 1, 8);
  DateTime at(int seconds) => base.add(Duration(seconds: seconds));
  final recording = RunRecording(
    id: 'test.csv',
    start: at(0),
    end: at(99),
    pointCount: 100,
    meters: 1000,
    longestGap: const Duration(seconds: 1),
  );

  Future<void> open(WidgetTester tester, String csv, {RunningSession? session}) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'readRecording');
      expect(call.arguments, {'id': 'test.csv'});
      return csv;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(MaterialApp(home: RouteMapScreen(recording: recording, session: session)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('mapa odliší běh od úseku před startem a po ukončení', (tester) async {
    final csv = [
      for (var i = 0; i < 100; i++) '${at(i).millisecondsSinceEpoch},${50 + i / 10000},15.0,3.0',
    ].join('\n');
    await open(tester, csv, session: RunningSession(start: at(10), end: at(80)));

    expect(tester.widget<PolylineLayer>(find.byType(PolylineLayer)).polylines.length, 3);
    expect(find.text('Start na hodinkách 08:00:10'), findsOneWidget);
    expect(find.text('Konec na hodinkách 08:01:20'), findsOneWidget);
    expect(find.text('Po ukončení na hodinkách'), findsOneWidget);
  });

  testWidgets('prázdný záznam místo mapy ukáže vysvětlení', (tester) async {
    await open(tester, '');
    expect(find.text('Záznam neobsahuje použitelné body.'), findsOneWidget);
  });
}
