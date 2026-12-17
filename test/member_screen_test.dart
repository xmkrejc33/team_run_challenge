import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:team_run_challenge/screens/member_screen.dart';
import 'package:team_run_challenge/utils/helpers.dart';

Map<String, dynamic> run(String team, double km, String start) =>
    {'team_name': team, 'km': km, 'start_time': start};

final challenge = <String, dynamic>{
  'id': 1,
  'name': 'Podzim',
  'team_names': 'Rychlíci, Šneci',
  'start_date': '2026-10-01',
  'end_date': '2026-10-31T12:00:00Z',
};

void main() {
  test('do výzvy patří jen běhy jejích týmů v jejím termínu', () {
    bool counts(String team, String start) =>
        isActivityInChallenge(run(team, 5, start), challenge);

    expect(counts(' rychlíci ', '2026-10-10T08:00:00Z'), isTrue);
    expect(counts('Jiní', '2026-10-10T08:00:00Z'), isFalse);
    expect(counts('Rychlíci', '2026-09-20T08:00:00Z'), isFalse);
    expect(counts('Rychlíci', '2026-11-05T08:00:00Z'), isFalse);
  });

  testWidgets('kilometry a běhy se mění podle vybrané výzvy', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: MemberScreen(
        userId: 'u1',
        runnerName: 'Jana',
        teamName: 'Rychlíci',
        loader: () async => (
          activities: [
            run('Rychlíci', 5, '2026-10-10T08:00:00Z'),
            run('Rychlíci', 7.5, '2026-11-10T08:00:00Z'),
          ],
          challenges: [
            challenge,
            {...challenge, 'id': 2, 'name': 'Cizí', 'team_names': 'Jiní'},
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Jana'), findsOneWidget);
    expect(find.text('12.5 km'), findsOneWidget);
    expect(find.text('Počet běhů: 2'), findsOneWidget);

    await tester.tap(find.text('Všechny běhy'));
    await tester.pumpAndSettle();
    expect(find.text('Cizí'), findsNothing);
    await tester.tap(find.text('Podzim').last);
    await tester.pumpAndSettle();
    expect(find.text('Naběháno ve výzvě'), findsOneWidget);
    expect(find.text('Počet běhů: 1'), findsOneWidget);
    expect(find.text('7.5 km'), findsNothing);
  });

  testWidgets('zobrazí se 5 běhů a zbytek až po rozbalení', (tester) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      home: MemberScreen(
        userId: 'u1',
        runnerName: 'Jana',
        teamName: 'Rychlíci',
        loader: () async => (
          activities: [
            for (var day = 10; day < 17; day++)
              run('Rychlíci', 2, '2026-10-${day}T08:00:00Z'),
          ],
          challenges: [challenge],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsNWidgets(5));
    expect(find.text('14.0 km'), findsOneWidget); // součet je ze všech běhů

    await tester.tap(find.text('Zobrazit všechny (7)'));
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsNWidgets(7));
    expect(find.text('Zobrazit méně'), findsOneWidget);
  });
}
