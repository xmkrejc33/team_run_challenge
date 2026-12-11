import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:team_run_challenge/main.dart' as app;
import 'package:team_run_challenge/screens/auth_screen.dart';
import 'package:team_run_challenge/utils/app_log.dart';

/// Kouřový test v simulátoru iPhonu na GitHub Actions: aplikace se spustí,
/// připojí se k Supabase a bez přihlášení ukáže přihlašovací obrazovku.
/// Obrazovky se Zdravím testovat nejde: systémový dialog o oprávnění
/// test neodklikne.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('aplikace nastartuje na přihlašovací obrazovku', (tester) async {
    await app.main();
    await tester.pumpAndSettle(const Duration(seconds: 2));

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(AppLog.lastError, isNull, reason: 'Při startu vznikla chyba: ${AppLog.lastError}');
  });
}
