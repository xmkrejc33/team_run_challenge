import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../utils/health_helper.dart';
import 'supabase_service.dart';

class BackgroundSyncStatus {
  /// Health Connect v telefonu umí čtení na pozadí.
  final bool supported;

  /// Uživatel povolil čtení běhů i na pozadí.
  final bool permission;

  /// Účet, kterému se běhy na pozadí ukládají, nebo null, když je ukládání vypnuté.
  final String? userId;
  final DateTime? lastRunAt;
  final String? lastResult;

  /// Systém aplikaci po několika měsících bez otevření uspí.
  final bool pausedWhenUnused;

  /// Telefon má vlastní nastavení automatického spouštění, jehož stav nejde přečíst.
  final bool autostartSetting;

  /// Jen iOS: uživatel má vypnuté Aktualizace na pozadí.
  final bool backgroundRefreshOff;

  BackgroundSyncStatus.fromMap(Map<dynamic, dynamic> map)
      : supported = map['supported'] as bool,
        permission = map['permission'] as bool,
        userId = map['userId'] as String?,
        lastRunAt = map['lastRunAt'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(map['lastRunAt'] as int),
        lastResult = map['lastResult'] as String?,
        pausedWhenUnused = map['pausedWhenUnused'] as bool,
        autostartSetting = map['autostartSetting'] as bool,
        backgroundRefreshOff = map['backgroundRefreshOff'] == true;

  bool get isOn => userId != null && permission;
}

/// Ukládání běhů se zavřenou aplikací. Odesílá je nativní kód s vlastním klíčem
/// zařízení, protože přihlášení je jen jedno a souběh s otevřenou aplikací by ho
/// mohl zneplatnit.
class BackgroundSync {
  static const MethodChannel _channel = MethodChannel('team_run_challenge/background_sync');

  static bool get isSupported => HealthHelper.isSupported;

  static Future<BackgroundSyncStatus> status() async =>
      BackgroundSyncStatus.fromMap((await _channel.invokeMethod<Map<dynamic, dynamic>>('status'))!);

  /// Požádá o oprávnění a zapne ukládání. Vrací false, když ho uživatel nepovolil.
  static Future<bool> enable(String userId) async {
    if (await _channel.invokeMethod<bool>('requestPermission') != true) return false;
    await _clear();
    final deviceKey = await SupabaseService.client.rpc<String>('register_sync_device');
    try {
      await _channel.invokeMethod<void>('configure', {
        'url': kSupabaseUrl,
        'apiKey': kSupabasePublishableKey,
        'deviceKey': deviceKey,
        'userId': userId,
      });
    } catch (_) {
      await _removeKey(deviceKey);
      rethrow;
    }
    return true;
  }

  static Future<void> disable() async {
    if (!isSupported) return;
    try {
      await _clear();
    } on PlatformException catch (e) {
      debugPrint('Vypnutí ukládání na pozadí selhalo: $e');
    }
  }

  static Future<void> _clear() async {
    final deviceKey = await _channel.invokeMethod<String>('clear');
    if (deviceKey != null) await _removeKey(deviceKey);
  }

  static Future<void> _removeKey(String deviceKey) async {
    try {
      await SupabaseService.client.rpc<void>('remove_sync_device', params: {'device_key': deviceKey});
    } catch (e) {
      // Telefon klíč už zapomněl, na serveru zůstane jen nepoužitelný otisk.
      debugPrint('Zrušení klíče zařízení selhalo: $e');
    }
  }

  static Future<void> openBackgroundSettings() => _channel.invokeMethod<void>('openBackgroundSettings');

  /// Stav pro diagnostiku.
  static Future<String> describe() async {
    try {
      final current = await status();
      if (!current.supported) return '${HealthHelper.providerName} neumí čtení na pozadí';
      if (current.userId == null) return 'vypnuto';
      final lastRun = current.lastRunAt?.toString().substring(0, 19) ?? 'zatím neproběhlo';
      return '${current.permission ? 'zapnuto' : 'chybí oprávnění'}, '
          '${current.backgroundRefreshOff ? 'vypnuté Aktualizace na pozadí, ' : ''}'
          'naposledy $lastRun: ${current.lastResult ?? '–'}';
    } on PlatformException catch (e) {
      return 'chyba: ${e.message}';
    }
  }
}
