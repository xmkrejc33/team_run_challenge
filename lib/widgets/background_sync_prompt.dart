import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/background_sync.dart';
import '../services/supabase_service.dart';
import '../utils/app_log.dart';
import '../utils/health_helper.dart';
import 'autostart_prompt.dart';

/// Vysvětlí, co se bude odesílat, a po souhlasu ukládání na pozadí zapne.
/// Vrací true, když je zapnuté.
Future<bool> askToEnableBackgroundSync(BuildContext context, String userId) async {
  final messenger = ScaffoldMessenger.of(context);
  final agreed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Ukládat běhy i při zavřené aplikaci?'),
      content: SingleChildScrollView(
        child: Text(
          '${HealthHelper.isAppleHealth ? 'Když v Apple Health přibude běh, aplikace ho sama odešle ' : 'Aplikace zhruba jednou za hodinu zkontroluje Health Connect a nové běhy sama odešle '}'
          'do týmové výzvy, i když ji neotevřete.\n\n'
          'Odesílá se totéž co při otevření: datum a čas začátku a konce běhu a vzdálenost. '
          'Uvidí je ostatní přihlášení uživatelé.\n\n'
          '${HealthHelper.isAppleHealth ? 'Aplikaci nezavírejte přejetím nahoru v přehledu aplikací, jinak se do dalšího otevření nic neodešle. ' : 'V dalším okně prosím povolte přístup k datům na pozadí. '}'
          'Ukládání můžete kdykoli vypnout v Nastavení.',
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Teď ne')),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Zapnout')),
      ],
    ),
  );
  if (agreed != true) return false;

  var enabled = false;
  String message;
  try {
    enabled = await BackgroundSync.enable(userId);
    message = enabled
        ? 'Běhy se budou ukládat i při zavřené aplikaci.'
        : 'Bez povolení přístupu na pozadí se běhy uloží jen po otevření aplikace.';
  } catch (e) {
    AppLog.error('Zapnutí ukládání na pozadí: $e');
    message = 'Ukládání na pozadí se nepodařilo zapnout. Zkuste to později v Nastavení.';
  }
  if (messenger.mounted) messenger.showSnackBar(SnackBar(content: Text(message)));
  return enabled;
}

/// Po první úspěšné synchronizaci jednou nabídne ukládání na pozadí.
Future<void> offerBackgroundSync(BuildContext context, String userId) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final askedKey = 'background_sync_asked_$userId';
    if (prefs.getBool(askedKey) == true) return;
    final status = await BackgroundSync.status();
    if (!status.supported || status.isOn || !context.mounted) return;
    await prefs.setBool(askedKey, true);
    if (context.mounted) await askToEnableBackgroundSync(context, userId);
  } catch (e) {
    // Nabídka nesmí pokazit právě dokončenou synchronizaci.
    AppLog.error('Nabídka ukládání na pozadí: $e');
  }
}

/// Přepínač v Nastavení a odkazy na nastavení telefonu, která ukládání omezují.
class BackgroundSyncTiles extends StatefulWidget {
  const BackgroundSyncTiles({super.key, required this.sharingEnabled});

  /// Bez souhlasu se sdílením běhů nejde ukládání zapnout.
  final bool sharingEnabled;

  @override
  State<BackgroundSyncTiles> createState() => _BackgroundSyncTilesState();
}

class _BackgroundSyncTilesState extends State<BackgroundSyncTiles> with WidgetsBindingObserver {
  BackgroundSyncStatus? _status;
  bool _isChanging = false;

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

  // Uživatel se mohl vrátit z nastavení telefonu.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final status = await BackgroundSync.status();
      if (mounted) setState(() => _status = status);
    } catch (e) {
      AppLog.error('Stav ukládání na pozadí: $e');
    }
  }

  Future<void> _set(bool enable) async {
    final userId = SupabaseService.client.auth.currentUser?.id;
    if (userId == null) return;
    setState(() => _isChanging = true);
    if (enable) {
      await askToEnableBackgroundSync(context, userId);
    } else {
      await BackgroundSync.disable();
    }
    await _refresh();
    if (mounted) setState(() => _isChanging = false);
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    if (status == null) return const SizedBox.shrink();
    final canChange = status.supported && widget.sharingEnabled && !_isChanging;
    return Column(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.cloud_sync_outlined),
          title: const Text('Ukládat i při zavřené aplikaci'),
          subtitle: Text(
            !status.supported
                ? 'Health Connect v tomto telefonu to neumí. Zkuste ho aktualizovat.'
                : status.userId != null && !status.permission
                    ? 'Chybí povolení v Health Connect. Zapněte znovu.'
                    : HealthHelper.isAppleHealth
                        ? 'Nové běhy se odešlou samy po odemčení telefonu. Aplikaci nezavírejte '
                            'přejetím nahoru v přehledu aplikací.'
                        : 'Nové běhy se odešlou samy, obvykle do hodiny nebo dvou.',
          ),
          value: status.isOn,
          onChanged: canChange ? _set : null,
        ),
        if (status.isOn && status.pausedWhenUnused)
          ListTile(
            leading: const Icon(Icons.hourglass_disabled_outlined),
            title: const Text('Neuspávat nepoužívanou aplikaci'),
            subtitle: const Text(
              'Když aplikaci několik měsíců neotevřete, telefon jí odebere oprávnění. '
              'Klepněte a vypněte pozastavení nepoužívané aplikace.',
            ),
            onTap: BackgroundSync.openBackgroundSettings,
          ),
        if (status.isOn && status.backgroundRefreshOff)
          const ListTile(
            leading: Icon(Icons.sync_disabled),
            title: Text('Zapněte Aktualizace na pozadí'),
            subtitle: Text('V Nastavení iPhonu jsou pro tuto aplikaci vypnuté, běhy se na pozadí neodešlou.'),
            onTap: BackgroundSync.openBackgroundSettings,
          ),
        if (status.isOn && status.autostartSetting)
          ListTile(
            leading: const Icon(Icons.restart_alt),
            title: const Text('Automatické spouštění'),
            subtitle: const Text('Na tomto telefonu ho povolte, jinak se běhy na pozadí nemusí uložit.'),
            onTap: () => showAutostartDialog(context),
          ),
      ],
    );
  }
}
