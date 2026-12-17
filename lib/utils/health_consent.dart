import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'health_helper.dart';

/// Souhlas se sdílením běhů z Health s týmem (App Review 5.1.3(i),
/// Health Connect policy). Ukládá se lokálně pro každý účet zvlášť:
/// true = souhlasí, false = souhlas vypnul v Nastavení, null = ještě nerozhodl.
class HealthConsent {
  static const String _prefsPrefix = 'health_sharing_consent_';

  static Future<bool?> get(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('$_prefsPrefix$userId');
  }

  static Future<void> set(String userId, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('$_prefsPrefix$userId', value);
  }

  /// Dialog s vysvětlením, co se sdílí. Vrací true jen při výslovném souhlasu.
  static Future<bool> showDialogFor(BuildContext context) async {
    final agreed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Sdílení běhů s týmem'),
        content: SingleChildScrollView(
          child: Text(
            'Aby se vaše běhy započítávaly do týmové výzvy, aplikace z ${HealthHelper.providerName} '
            'odešle na svůj server u každého běhu jen datum a čas začátku a konce a uběhnutou vzdálenost.\n\n'
            'Tyto údaje spolu s vaším jménem běžce a týmem uvidí ostatní přihlášení uživatelé aplikace '
            '(členové týmů a účastníci výzev).\n\n'
            'Tep ani jiné zdravotní údaje se neodesílají. Souhlas můžete kdykoli vypnout v Nastavení, '
            'své běhy smazat v Profilu a v Nastavení smazat i celý účet včetně všech dat.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Nesouhlasím'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Souhlasím'),
          ),
        ],
      ),
    );
    return agreed == true;
  }
}
