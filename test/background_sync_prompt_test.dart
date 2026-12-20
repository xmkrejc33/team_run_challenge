import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:team_run_challenge/widgets/background_sync_prompt.dart';

void main() {
  const channel = MethodChannel('team_run_challenge/background_sync');
  late List<String> calls;

  Future<BuildContext> pumpApp(
    WidgetTester tester, {
    bool supported = true,
    String? userId,
    Widget body = const SizedBox(),
  }) async {
    calls = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'status' => {
            'supported': supported,
            'permission': userId != null,
            'userId': userId,
            'lastRunAt': null,
            'lastResult': null,
            'pausedWhenUnused': true,
            'autostartSetting': false,
          },
        'requestPermission' => false,
        _ => null,
      };
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: body)));
    await tester.pumpAndSettle();
    return tester.element(find.byType(Scaffold));
  }

  testWidgets('nabídka se po odmítnutí podruhé neukáže a nic nezapne', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final context = await pumpApp(tester);
    final offer = offerBackgroundSync(context, 'u1');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Teď ne'));
    await tester.pumpAndSettle();
    await offer;
    expect(calls, ['status']);

    await offerBackgroundSync(context.mounted ? context : tester.element(find.byType(Scaffold)), 'u1');
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('bez povolení v systému se nic nenastaví', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final context = await pumpApp(tester);
    final offer = offerBackgroundSync(context, 'u1');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zapnout'));
    await tester.pumpAndSettle();
    await offer;
    expect(calls, ['status', 'requestPermission']);
    expect(find.textContaining('Bez povolení'), findsOneWidget);
  });

  testWidgets('telefon bez podpory nabídku neukáže', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final context = await pumpApp(tester, supported: false);
    await offerBackgroundSync(context, 'u1');
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('zapnuté ukládání upozorní na uspávání nepoužívané aplikace', (tester) async {
    await pumpApp(tester, userId: 'u1', body: const BackgroundSyncTiles(sharingEnabled: true));
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    await tester.tap(find.text('Neuspávat nepoužívanou aplikaci'));
    expect(calls.last, 'openBackgroundSettings');
  });

  testWidgets('bez souhlasu se sdílením nejde ukládání zapnout', (tester) async {
    await pumpApp(tester, body: const BackgroundSyncTiles(sharingEnabled: false));
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged, isNull);
  });
}
