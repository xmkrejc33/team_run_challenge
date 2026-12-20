import 'package:flutter_test/flutter_test.dart';
import 'package:team_run_challenge/utils/session_distance.dart';

void main() {
  DateTime at(int hour, int minute, [int second = 0]) => DateTime(2026, 12, 20, hour, minute, second);
  DistanceEntry entry(DateTime start, DateTime end, double meters) =>
      DistanceEntry(start: start, end: end, meters: meters);
  final start = at(7, 21, 23);
  final end = at(7, 45, 12);

  test('záznam za celý běh má přednost před průběžnými úseky', () {
    // Skutečná data z 20. 12. 2026, prostý součet dával 5852 m.
    expect(
      sessionDistanceMeters([
        entry(start, end, 3870),
        entry(at(7, 30), at(7, 39), 1154),
        entry(at(7, 40), at(7, 49), 828),
      ], start, end),
      3870,
    );
  });

  test('navazující úseky se sečtou', () {
    expect(
      sessionDistanceMeters([
        entry(at(7, 35), end, 1500),
        entry(start, at(7, 35), 2000),
      ], start, end),
      3500,
    );
  });

  test('z překryvu se počítá jen nezapočtená část', () {
    expect(
      sessionDistanceMeters([
        entry(at(7, 22, 30), at(7, 32, 30), 1000),
        entry(at(7, 27, 30), at(7, 37, 30), 1000),
        entry(at(7, 25), at(7, 26), 200),
      ], start, end),
      closeTo(1500, 0.001),
    );
  });

  test('bez záznamů je vzdálenost nulová', () {
    expect(sessionDistanceMeters(const [], start, end), 0);
  });
}
