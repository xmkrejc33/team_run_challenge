/// Jeden záznam vzdálenosti z Health Connect.
class DistanceEntry {
  final DateTime start;
  final DateTime end;
  final double meters;

  const DistanceEntry({required this.start, required this.end, required this.meters});

  factory DistanceEntry.fromMap(Map<dynamic, dynamic> map) => DistanceEntry(
        start: DateTime.fromMillisecondsSinceEpoch(map['startMillis'] as int),
        end: DateTime.fromMillisecondsSinceEpoch(map['endMillis'] as int),
        meters: (map['meters'] as num).toDouble(),
      );
}

/// Vzdálenost běhu bez dvojího započítání.
///
/// Některé aplikace zapíšou záznam za celý běh a později k němu přidají i průběžné
/// úseky z denní chůze. Když existuje záznam odpovídající celému běhu, platí jen ten.
/// Jinak se záznamy sčítají a z překryvu se počítá jen dosud nezapočtená část.
double sessionDistanceMeters(List<DistanceEntry> entries, DateTime start, DateTime end) {
  const tolerance = Duration(minutes: 1);
  Duration deviation(DistanceEntry e) => e.start.difference(start).abs() + e.end.difference(end).abs();
  final whole = entries
      .where((e) =>
          e.meters > 0 &&
          e.start.difference(start).abs() <= tolerance &&
          e.end.difference(end).abs() <= tolerance)
      .toList()
    ..sort((a, b) => deviation(a).compareTo(deviation(b)));
  // U běhu kratšího než tolerance by „celému běhu“ odpovídal i jeho úsek.
  if (whole.isNotEmpty && end.difference(start) > tolerance * 2) return whole.first.meters;

  final sorted = [...entries]..sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : b.end.compareTo(a.end);
    });
  var total = 0.0;
  DateTime? coveredUntil;
  for (final entry in sorted) {
    final covered = coveredUntil;
    if (covered == null || !entry.start.isBefore(covered)) {
      total += entry.meters;
    } else if (entry.end.isAfter(covered)) {
      total += entry.meters *
          entry.end.difference(covered).inMilliseconds /
          entry.end.difference(entry.start).inMilliseconds;
    }
    if (covered == null || entry.end.isAfter(covered)) coveredUntil = entry.end;
  }
  return total;
}
