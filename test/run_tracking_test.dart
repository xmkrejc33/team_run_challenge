import 'package:flutter_test/flutter_test.dart';
import 'package:team_run_challenge/utils/health_helper.dart';
import 'package:team_run_challenge/utils/run_tracking.dart';

void main() {
  final base = DateTime(2026, 12, 18, 6);
  RunRecording recording(int fromSeconds, int toSeconds) => RunRecording(
        id: 'test.csv',
        start: base.add(Duration(seconds: fromSeconds)),
        end: base.add(Duration(seconds: toSeconds)),
        pointCount: 100,
        meters: 1000,
        longestGap: const Duration(seconds: 2),
      );
  RunningSession session(int fromSeconds, int toSeconds) => RunningSession(
        start: base.add(Duration(seconds: fromSeconds)),
        end: base.add(Duration(seconds: toSeconds)),
      );

  test('záznam se přiřadí k běhu s největším překryvem', () {
    final longer = session(0, 1200);
    expect(recording(45, 1380).matchingSession([session(1300, 1400), longer]), same(longer));
  });

  test('záznam bez překryvu nepatří k žádnému běhu', () {
    expect(recording(0, 100).matchingSession([session(100, 200)]), isNull);
  });

  test('popis uvádí, kolik na začátku a na konci chybí', () {
    expect(recording(45, 1380).describe([session(0, 1200)]), contains('na začátku chybí 45 s, na konci 0 s'));
  });
}
