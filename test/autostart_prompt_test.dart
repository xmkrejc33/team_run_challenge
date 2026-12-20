import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:team_run_challenge/widgets/autostart_prompt.dart';

void main() {
  const channel = MethodChannel('team_run_challenge/run_tracking');

  Future<List<String>> remind(WidgetTester tester, {required bool missed}) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'autostartMissed' ? missed : null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    final key = GlobalKey<ScaffoldMessengerState>();
    await tester.pumpWidget(MaterialApp(scaffoldMessengerKey: key, home: const Scaffold()));
    await remindAutostartIfMissed(key.currentState!);
    await tester.pumpAndSettle();
    return calls;
  }

  testWidgets('připomínka otevře nastavení a podruhé se neukáže', (tester) async {
    final calls = await remind(tester, missed: true);
    await tester.tap(find.text('Otevřít nastavení'));
    await tester.pumpAndSettle();
    expect(calls, ['autostartMissed', 'acknowledgeAutostart', 'openAutostartSettings']);
    expect(find.byType(MaterialBanner), findsNothing);
  });

  testWidgets('když systém aplikaci spustil, nic se nepřipomíná', (tester) async {
    expect(await remind(tester, missed: false), ['autostartMissed']);
    expect(find.byType(MaterialBanner), findsNothing);
  });
}
