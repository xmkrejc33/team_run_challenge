import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../utils/health_helper.dart';
import '../utils/route_track.dart';
import '../utils/run_tracking.dart';

const _beforeColor = Color(0xFF616161);
const _runColor = Color(0xFFE65100);
const _afterColor = Color(0xFF6A1B9A);

/// Nahraná trasa na mapě. Trasa zůstává v telefonu, z internetu se stahuje jen podklad.
class RouteMapScreen extends StatefulWidget {
  final RunRecording recording;

  /// Běh z hodinek, ke kterému záznam patří.
  final RunningSession? session;

  const RouteMapScreen({super.key, required this.recording, this.session});

  @override
  State<RouteMapScreen> createState() => _RouteMapScreenState();
}

class _RouteMapScreenState extends State<RouteMapScreen> {
  late final Future<RouteTrack> _track = _load();

  Future<RouteTrack> _load() async => RouteTrack.fromPoints(
        await RunTracking.recordingPoints(widget.recording),
        start: widget.session?.start,
        end: widget.session?.end,
      );

  @override
  Widget build(BuildContext context) {
    final start = widget.session?.start ?? widget.recording.start;
    return Scaffold(
      appBar: AppBar(title: Text('Běh ${start.day}. ${start.month}. ${start.year}')),
      body: FutureBuilder<RouteTrack>(
        future: _track,
        builder: (context, snapshot) {
          final track = snapshot.data;
          if (snapshot.hasError) {
            final error = snapshot.error;
            return Center(
              child: Text('Trasu nejde načíst: ${error is PlatformException ? error.message : error}'),
            );
          }
          if (track == null) return const Center(child: CircularProgressIndicator());
          if (track.all.isEmpty) return const Center(child: Text('Záznam neobsahuje použitelné body.'));
          return Column(
            children: [
              Expanded(child: _map(track)),
              SafeArea(top: false, child: _legend(track)),
            ],
          );
        },
      ),
    );
  }

  Widget _map(RouteTrack track) => FlutterMap(
        options: MapOptions(
          initialCameraFit: CameraFit.coordinates(
            coordinates: track.all,
            padding: const EdgeInsets.all(36),
            maxZoom: 17,
          ),
          maxZoom: 19,
          interactionOptions: const InteractionOptions(
            flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
          ),
        ),
        children: [
          TileLayer(
            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            maxNativeZoom: 19,
            // Pravidla OpenStreetMap vyžadují, aby se aplikace představila.
            userAgentPackageName: 'com.example.team_run_challenge',
          ),
          PolylineLayer(
            polylines: [
              if (track.before.length > 1) _line(track.before, _beforeColor, dotted: true),
              if (track.run.length > 1) _line(track.run, _runColor),
              if (track.after.length > 1) _line(track.after, _afterColor, dotted: true),
            ],
          ),
          if (track.run.isNotEmpty)
            MarkerLayer(
              markers: [
                _dot(track.run.last, const Color(0xFFC62828)),
                _dot(track.run.first, const Color(0xFF2E7D32)),
              ],
            ),
          SimpleAttributionLayer.singleLink(text: '© přispěvatelé OpenStreetMap'),
        ],
      );

  Polyline _line(List<LatLng> points, Color color, {bool dotted = false}) => Polyline(
        points: points,
        color: color,
        strokeWidth: 4,
        pattern: dotted ? const StrokePattern.dotted() : const StrokePattern.solid(),
      );

  Marker _dot(LatLng point, Color color) => Marker(
        point: point,
        width: 18,
        height: 18,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
        ),
      );

  Widget _legend(RouteTrack track) {
    final session = widget.session;
    final recording = widget.recording;
    final startsLate = session == null || recording.start.isAfter(session.start);
    final endsEarly = session == null || recording.end.isBefore(session.end);
    String time(DateTime value) => value.toString().substring(11, 19);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 16,
        runSpacing: 6,
        children: [
          if (track.run.isNotEmpty) ...[
            _legendItem(
              const Color(0xFF2E7D32),
              startsLate
                  ? 'Začátek nahrávání ${time(recording.start)}'
                  : 'Start na hodinkách ${time(session.start)}',
            ),
            _legendItem(
              const Color(0xFFC62828),
              endsEarly
                  ? 'Konec nahrávání ${time(recording.end)}'
                  : 'Konec na hodinkách ${time(session.end)}',
            ),
          ],
          if (track.before.length > 1) _legendItem(_beforeColor, 'Před startem'),
          if (track.after.length > 1) _legendItem(_afterColor, 'Po ukončení na hodinkách'),
        ],
      ),
    );
  }

  Widget _legendItem(Color color, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 12, color: color),
          const SizedBox(width: 6),
          Flexible(child: Text(label)),
        ],
      );
}
