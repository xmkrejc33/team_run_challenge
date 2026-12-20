import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/health_helper.dart';
import '../utils/run_tracking.dart';
import '../widgets/autostart_prompt.dart';
import 'route_map_screen.dart';

/// Ovládání zkušebního automatického záznamu trasy v diagnostice.
class RunTrackingCard extends StatefulWidget {
  const RunTrackingCard({super.key});

  @override
  State<RunTrackingCard> createState() => _RunTrackingCardState();
}

class _RunTrackingCardState extends State<RunTrackingCard> with WidgetsBindingObserver {
  RunTrackingStatus? _status;
  List<RunningSession> _sessions = const [];
  String? _error;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Po návratu ze systémového nastavení ukáže aktuální oprávnění.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_isBusy) _refresh();
  }

  Future<void> _refresh() => _run(() async {});

  /// Provede akci a načte nový stav.
  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _isBusy = true;
      _error = null;
    });
    String? error;
    RunTrackingStatus? status;
    var sessions = _sessions;
    try {
      await action();
    } on PlatformException catch (e) {
      error = e.message ?? e.code;
    }
    try {
      status = await RunTracking.status();
      sessions = await RunTracking.recentSessions();
    } on PlatformException catch (e) {
      error ??= e.message ?? e.code;
    }
    if (!mounted) return;
    setState(() {
      _status = status ?? _status;
      _sessions = sessions;
      _error = error;
      _isBusy = false;
    });
  }

  // Služba se spouští a ukončuje s malým zpožděním, stav proto čteme až po chvíli.
  Future<void> _runService(Future<void> Function() action) => _run(() async {
        await action();
        await Future<void>.delayed(const Duration(milliseconds: 700));
      });

  Future<void> _enable() async {
    final agreed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Automatický záznam trasy'),
        content: const SingleChildScrollView(
          child: Text(
            'Když telefon rozpozná, že běžíte, aplikace začne nahrávat vaši polohu, '
            'i když je zavřená nebo se nepoužívá. Po skončení běhu nahrávání vypne.\n\n'
            'Aby nechyběl začátek, už při chůzi dočasně ukládá polohu, pokud GPS zapne jiná '
            'aplikace, třeba ta od hodinek. Když běh nezačne, tyto body smaže.\n\n'
            'Je to zkušební funkce. Trasa zůstává jen v tomto telefonu, nikam se neodesílá '
            'a zůstane uložená, dokud ji nesmažete tlačítkem „Smazat záznamy“.\n\n'
            'V dalším kroku povolte přesnou polohu a potom u polohy vyberte „Povolit vždy“.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Zrušit')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Pokračovat')),
        ],
      ),
    );
    if (agreed != true || !mounted) return;
    await _run(RunTracking.enable);
    final status = _status;
    if (mounted && _error == null && status != null && status.enabled && status.autostartSetting) {
      await showAutostartDialog(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Automatický záznam trasy (zkušební)', style: TextStyle(fontWeight: FontWeight.bold)),
            if (_error != null)
              Text('Chyba: $_error', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (status == null)
              const Text('Načítám…')
            else if (!status.supported)
              const Text('Potřebuje Android 10 nebo novější.')
            else
              ..._controls(status),
          ],
        ),
      ),
    );
  }

  List<Widget> _controls(RunTrackingStatus status) => [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(status.recording ? 'Právě nahrávám' : 'Nahrávat při rozpoznání běhu'),
          value: status.enabled,
          onChanged: _isBusy ? null : (on) => on ? _enable() : _runService(RunTracking.disable),
        ),
        if (status.missing.isNotEmpty) ...[
          Text('Ještě povolte: ${status.missing.join(', ')}'),
          const TextButton(
            onPressed: RunTracking.openAppSettings,
            child: Text('Otevřít nastavení aplikace'),
          ),
        ],
        if (status.enabled && status.autostartSetting)
          TextButton(
            onPressed: () => showAutostartDialog(context),
            child: const Text('Automatické spouštění po restartu'),
          ),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: _isBusy
                  ? null
                  : () => _runService(status.recording ? RunTracking.stopRecording : RunTracking.startManual),
              child: Text(status.recording ? 'Ukončit nahrávání' : 'Vyzkoušet nahrávání'),
            ),
            OutlinedButton(
              onPressed: _isBusy ? null : _refresh,
              child: const Text('Obnovit'),
            ),
            OutlinedButton(
              onPressed: _isBusy ? null : () => _run(RunTracking.deleteRecordings),
              child: const Text('Smazat záznamy'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (status.recordings.isEmpty) const Text('Zatím žádný záznam.'),
        for (final recording in status.recordings.reversed)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(recording.describe(_sessions)),
                TextButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => RouteMapScreen(
                        recording: recording,
                        session: recording.matchingSession(_sessions),
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Zobrazit na mapě'),
                ),
              ],
            ),
          ),
        if (status.log.isNotEmpty)
          Text(
            status.log.reversed.take(15).join('\n'),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
          ),
      ];
}
