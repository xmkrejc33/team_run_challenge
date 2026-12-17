import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../utils/app_log.dart';
import '../utils/health_consent.dart';
import '../utils/health_helper.dart';

/// Skrytá diagnostická obrazovka pro testování bez Macu (TestFlight, test
/// u kamaráda). Otevře se dlouhým podržením nadpisu Profil.
class DebugScreen extends StatefulWidget {
  const DebugScreen({super.key});

  @override
  State<DebugScreen> createState() => _DebugScreenState();
}

class _DebugScreenState extends State<DebugScreen> {
  final Map<String, String> _info = {};
  List<String> _nativeLog = const [];
  bool _isLoading = true;
  bool _isLoadingRuns = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _isLoading = true);
    final user = Supabase.instance.client.auth.currentUser;
    final info = <String, String>{
      'Platforma': HealthHelper.isSupported ? HealthHelper.providerName : 'nepodporováno',
      'Účet': user == null ? 'nepřihlášen' : '${user.email ?? '?'} (${user.id.substring(0, 8)}…)',
    };
    if (user != null) {
      final consent = await HealthConsent.get(user.id);
      info['Souhlas se sdílením'] = switch (consent) {
        true => 'ano',
        false => 'vypnutý v Nastavení',
        null => 'zatím nerozhodnuto',
      };
    }
    if (HealthHelper.isSupported) {
      info['Zdraví dostupné'] = (await HealthHelper.checkHealthConnectAvailability()) ? 'ano' : 'ne';
      if (HealthHelper.isAppleHealth) {
        // iOS neprozrazuje, zda uživatel čtení povolil; jen zda se už ptal.
        info['Žádost o oprávnění'] = await HealthHelper.authorizationRequestStatus();
      }
    }
    final nativeLog = await HealthHelper.nativeLog();
    if (!mounted) return;
    setState(() {
      _info
        ..clear()
        ..addAll(info);
      _nativeLog = nativeLog;
      _isLoading = false;
    });
  }

  Future<void> _loadRuns() async {
    setState(() => _isLoadingRuns = true);
    final end = DateTime.now();
    final start = end.subtract(const Duration(days: 60));
    String summary;
    try {
      final sessions = await HealthHelper.loadRunningSessionsFromNative(start, end);
      var totalMeters = 0.0;
      for (final session in sessions) {
        totalMeters += await HealthHelper.loadSessionDistanceMetersNative(
          start: session.start,
          end: session.end,
          originPackage: session.originPackage,
        );
      }
      summary = '${sessions.length} běhů, ${(totalMeters / 1000).toStringAsFixed(1)} km';
      AppLog.add('Debug: běhy za 60 dní: $summary');
    } catch (e) {
      summary = 'chyba: $e';
      AppLog.error('Debug: načtení běhů: $e');
    }
    if (!mounted) return;
    setState(() {
      _info['Běhy za 60 dní'] = summary;
      _isLoadingRuns = false;
    });
    await _refresh();
  }

  String _report() {
    final buffer = StringBuffer('Team Run Challenge – diagnostika ${DateTime.now()}\n');
    _info.forEach((key, value) => buffer.writeln('$key: $value'));
    if (AppLog.lastError != null) {
      buffer.writeln('Poslední chyba (${AppLog.lastErrorAt}): ${AppLog.lastError}');
    }
    if (_nativeLog.isNotEmpty) {
      buffer
        ..writeln('\n--- Nativní log ---')
        ..writeAll(_nativeLog, '\n')
        ..writeln();
    }
    buffer
      ..writeln('\n--- Log aplikace ---')
      ..writeAll(AppLog.lines, '\n');
    return buffer.toString();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _report()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Diagnostika zkopírována do schránky.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final logLines = AppLog.lines.reversed.toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Diagnostika'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), tooltip: 'Obnovit', onPressed: _refresh),
          IconButton(icon: const Icon(Icons.copy), tooltip: 'Kopírovat vše', onPressed: _copy),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Vymazat log',
            onPressed: () => setState(AppLog.clear),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
              children: [
                for (final entry in _info.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text.rich(TextSpan(children: [
                      TextSpan(text: '${entry.key}: ', style: const TextStyle(fontWeight: FontWeight.bold)),
                      TextSpan(text: entry.value),
                    ])),
                  ),
                if (AppLog.lastError != null)
                  Card(
                    color: Colors.red.shade50,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text('Poslední chyba (${AppLog.lastErrorAt}):\n${AppLog.lastError}'),
                    ),
                  ),
                if (HealthHelper.isSupported) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _isLoadingRuns ? null : _loadRuns,
                    icon: _isLoadingRuns
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.directions_run),
                    label: const Text('Načíst běhy za 60 dní (nic neodesílá)'),
                  ),
                ],
                if (_nativeLog.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Text('Nativní log (HealthKit)', style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  _LogBox(lines: _nativeLog.reversed.toList()),
                ],
                const SizedBox(height: 16),
                Text('Log aplikace (${logLines.length} řádků, nejnovější nahoře)',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                _LogBox(lines: logLines),
              ],
            ),
    );
  }
}

class _LogBox extends StatelessWidget {
  const _LogBox({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(6),
      ),
      child: SelectableText(
        lines.isEmpty ? '(prázdné)' : lines.join('\n'),
        style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.white),
      ),
    );
  }
}
