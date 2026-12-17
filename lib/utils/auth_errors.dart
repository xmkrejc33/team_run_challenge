import 'package:supabase_flutter/supabase_flutter.dart';

/// Srozumitelná hláška k chybě přihlášení, registrace nebo ověření kódu.
String authErrorMessage(Object error) {
  if (error is AuthWeakPasswordException) return _weakPassword;
  if (error is AuthException) {
    switch (error.code) {
      case 'user_already_exists':
      case 'email_exists':
        return 'Na tento e-mail už účet existuje. Přihlaste se k němu.';
      case 'invalid_credentials':
        return 'Nesprávný e-mail nebo heslo.';
      case 'email_address_invalid':
      case 'validation_failed':
        return 'Zadejte platný e-mail.';
      case 'otp_expired':
        return 'Kód je nesprávný nebo už neplatí. Zkontrolujte ho, nebo si nechte poslat nový.';
      case 'weak_password':
        return _weakPassword;
      case 'same_password':
        return 'Nové heslo musí být jiné než to dosavadní.';
      case 'over_email_send_rate_limit':
      case 'over_request_rate_limit':
        return 'Příliš mnoho pokusů. Počkejte chvíli a zkuste to znovu.';
    }
  }
  return 'Chyba: $error';
}

const _weakPassword = 'Heslo je příliš slabé, použijte alespoň 6 znaků.';
