import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/run_tracking.dart';

/// Na telefonech s vlastním nastavením „Automatické spouštění“ (Xiaomi, Redmi, Poco)
/// vysvětlí, proč ho povolit. Zapnout ho může jen uživatel sám.
Future<void> showAutostartDialog(BuildContext context) async {
  final open = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Povolte automatické spouštění'),
      content: const Text(
        'Tento telefon po restartu nebo aktualizaci nepustí aplikaci, dokud ji sami neotevřete. '
        'Běh by se pak nenahrál.\n\n'
        'Na další obrazovce najděte team_run_challenge a zapněte přepínač. '
        'Bez toho aplikaci po každém restartu jednou otevřete.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Teď ne')),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Otevřít nastavení')),
      ],
    ),
  );
  if (open == true) await RunTracking.openAutostartSettings();
}

/// Připomínka, když systém aplikaci po restartu nebo aktualizaci opravdu nespustil.
Future<void> remindAutostartIfMissed(ScaffoldMessengerState messenger) async {
  try {
    if (!await RunTracking.autostartMissed() || !messenger.mounted) return;
  } on PlatformException {
    return;
  }

  Future<void> close({required bool openSettings}) async {
    messenger.hideCurrentMaterialBanner();
    await RunTracking.acknowledgeAutostart();
    if (openSettings) await RunTracking.openAutostartSettings();
  }

  messenger.showMaterialBanner(MaterialBanner(
    content: const Text(
      'Telefon po restartu nebo aktualizaci aplikaci sám nespustil. Běh by se nemusel nahrát, '
      'dokud ji neotevřete. Pomůže povolit automatické spouštění.',
    ),
    actions: [
      TextButton(onPressed: () => close(openSettings: false), child: const Text('Teď ne')),
      TextButton(onPressed: () => close(openSettings: true), child: const Text('Otevřít nastavení')),
    ],
  ));
}
