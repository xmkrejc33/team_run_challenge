import 'dart:math';

import 'package:latlong2/latlong.dart';

/// Bod nahrané trasy.
class RoutePoint {
  final DateTime time;
  final LatLng position;
  final double accuracy;

  const RoutePoint(this.time, this.position, this.accuracy);
}

/// Trasa připravená pro mapu, rozdělená podle času běhu na hodinkách.
class RouteTrack {
  final List<LatLng> before;
  final List<LatLng> run;
  final List<LatLng> after;

  const RouteTrack({required this.before, required this.run, required this.after});

  /// Bez časů běhu patří celý záznam do [run]. Sousední části sdílejí krajní bod,
  /// aby čára nebyla přerušená.
  factory RouteTrack.fromPoints(List<RoutePoint> points, {DateTime? start, DateTime? end}) {
    final usable = points.where((p) => p.accuracy <= 30).toList();
    final line = _smooth(usable);
    var from = start == null ? 0 : usable.indexWhere((p) => !p.time.isBefore(start));
    if (from < 0) from = usable.length;
    var to = end == null ? usable.length : usable.indexWhere((p) => p.time.isAfter(end));
    if (to < 0) to = usable.length;
    to = max(from, to);
    return RouteTrack(
      before: from == 0 ? const [] : line.sublist(0, min(from + 1, line.length)),
      run: line.sublist(from, to),
      after: to == line.length ? const [] : line.sublist(max(0, to - 1)),
    );
  }

  List<LatLng> get all => [...before, ...run, ...after];

  /// Průměr s dvěma sousedy na každé straně potlačí drobné kmitání GPS.
  static List<LatLng> _smooth(List<RoutePoint> points) => [
        for (var i = 0; i < points.length; i++)
          () {
            // Na krajích se okno zmenší souměrně, aby se začátek ani konec neposunul.
            final reach = min(2, min(i, points.length - 1 - i));
            final window = points.sublist(i - reach, i + reach + 1);
            return LatLng(
              window.fold(0.0, (sum, p) => sum + p.position.latitude) / window.length,
              window.fold(0.0, (sum, p) => sum + p.position.longitude) / window.length,
            );
          }(),
      ];
}
