import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:team_run_challenge/screens/email_code_screen.dart';
import 'package:team_run_challenge/utils/auth_errors.dart';

void main() {
  Future<void> open(WidgetTester tester, EmailCodePurpose purpose) => tester.pumpWidget(
        MaterialApp(home: EmailCodeScreen(email: 'a@example.com', purpose: purpose)),
      );

  testWidgets('obnova hesla chce kód i nové heslo', (tester) async {
    await open(tester, EmailCodePurpose.resetPassword);
    expect(find.byType(TextField), findsNWidgets(2));

    await tester.enterText(find.byType(TextField).first, '12345678');
    await tester.enterText(find.byType(TextField).last, 'abc');
    await tester.tap(find.byType(ElevatedButton));
    await tester.pump();
    expect(find.text('Nové heslo musí mít alespoň 6 znaků.'), findsOneWidget);
  });

  testWidgets('ověření e-mailu chce jen kód', (tester) async {
    await open(tester, EmailCodePurpose.confirmSignUp);
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.byType(ElevatedButton));
    await tester.pump();
    expect(find.text('Zadejte kód z e-mailu.'), findsOneWidget);
  });

  test('známé chyby mají českou hlášku', () {
    expect(authErrorMessage(const AuthException('x', code: 'otp_expired')), contains('Kód je nesprávný'));
    expect(authErrorMessage(const AuthException('x', code: 'user_already_exists')), contains('účet existuje'));
  });
}
