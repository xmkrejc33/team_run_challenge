import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:team_run_challenge/utils/route_track.dart';
import 'package:team_run_challenge/utils/run_tracking.dart';

void main() {
  final base = DateTime(2026, 1, 1, 8);
  DateTime at(int seconds) => base.add(Duration(seconds: seconds));
  final points = [for (var i = 0; i < 10; i++) RoutePoint(at(i), LatLng(50 + i / 1000, 15), 3)];

  test('trasa se rozdělí podle času na hodinkách a části na sebe navazují', () {
    final track = RouteTrack.fromPoints(points, start: at(3), end: at(6));
    expect(track.run.length, 4);
    expect(track.before.last, track.run.first);
    expect(track.after.first, track.run.last);
    expect(track.run.first.latitude, closeTo(50.003, 1e-9));
  });

  test('bez běhu z hodinek se ukáže celý záznam i s přesným začátkem a koncem', () {
    final track = RouteTrack.fromPoints(points);
    expect(track.run.length, 10);
    expect(track.before, isEmpty);
    expect(track.after, isEmpty);
    expect(track.run.first, points.first.position);
    expect(track.run.last, points.last.position);
  });

  test('běh mimo záznam ani prázdný záznam nespadne', () {
    expect(RouteTrack.fromPoints(points, start: at(100), end: at(200)).run, isEmpty);
    expect(RouteTrack.fromPoints(points, start: at(-200), end: at(-100)).run, isEmpty);
    expect(RouteTrack.fromPoints(const [], start: at(0), end: at(1)).all, isEmpty);
  });

  test('neúplný řádek záznamu se přeskočí', () {
    final parsed = RunTracking.parsePoints('1000,50.0,15.0,3.5\n2000,50.1,15.1,4\n3000,50.2');
    expect(parsed.length, 2);
    expect(parsed.last.position, const LatLng(50.1, 15.1));
  });
}
