import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../utils/auth_errors.dart';
import 'dashboard_screen.dart';

enum EmailCodePurpose { confirmSignUp, resetPassword }

/// Zadání kódu z e-mailu: dokončení registrace, nebo nastavení nového hesla.
/// Kód se při otevření obrazovky neposílá, to dělá volající.
class EmailCodeScreen extends StatefulWidget {
  const EmailCodeScreen({super.key, required this.email, required this.purpose});

  final String email;
  final EmailCodePurpose purpose;

  @override
  State<EmailCodeScreen> createState() => _EmailCodeScreenState();
}

class _EmailCodeScreenState extends State<EmailCodeScreen> {
  final _codeController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isBusy = false;

  // Kód jde použít jen jednou. Když po něm selže uložení hesla (např. je
  // slabé), další pokus už musí ověření přeskočit.
  bool _codeVerified = false;

  bool get _isReset => widget.purpose == EmailCodePurpose.resetPassword;

  @override
  void dispose() {
    _codeController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _showMessage(String text, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), backgroundColor: isError ? Colors.red : null),
    );
  }

  Future<void> _submit() async {
    final code = _codeController.text.trim();
    // Heslo se ořezává stejně jako při přihlášení a registraci.
    final password = _passwordController.text.trim();
    if (!_codeVerified && code.isEmpty) {
      _showMessage('Zadejte kód z e-mailu.', isError: true);
      return;
    }
    if (_isReset && password.length < 6) {
      _showMessage('Nové heslo musí mít alespoň 6 znaků.', isError: true);
      return;
    }

    setState(() => _isBusy = true);
    try {
      final auth = Supabase.instance.client.auth;
      if (!_codeVerified) {
        await auth.verifyOTP(
          email: widget.email,
          token: code,
          type: _isReset ? OtpType.recovery : OtpType.signup,
        );
        _codeVerified = true;
      }
      if (_isReset) await auth.updateUser(UserAttributes(password: password));
      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const ChallengeDashboard(syncOnStart: true)),
        (route) => false,
      );
    } catch (e) {
      _showMessage(authErrorMessage(e), isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _resend() async {
    setState(() => _isBusy = true);
    try {
      final auth = Supabase.instance.client.auth;
      if (_isReset) {
        await auth.resetPasswordForEmail(widget.email);
      } else {
        await auth.resend(email: widget.email, type: OtpType.signup);
      }
      _showMessage('Poslali jsme nový kód. Platí jen ten nejnovější.');
    } catch (e) {
      _showMessage(authErrorMessage(e), isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isReset ? 'Nové heslo' : 'Ověření e-mailu'),
        backgroundColor: Colors.orange,
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Card(
            elevation: 4,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Neprozrazujeme, jestli účet s tímto e-mailem existuje.
                  Text(
                    _isReset
                        ? 'Pokud k adrese ${widget.email} existuje účet, poslali jsme na ni kód. '
                            'Zadejte ho a zvolte si nové heslo.'
                        : 'Na adresu ${widget.email} jsme poslali kód. Zadáním dokončíte registraci.',
                  ),
                  const SizedBox(height: 8),
                  const Text('E-mail nedorazil? Podívejte se i do spamu.'),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _codeController,
                    enabled: !_codeVerified,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    autofillHints: const [AutofillHints.oneTimeCode],
                    decoration: const InputDecoration(labelText: 'Kód z e-mailu', border: OutlineInputBorder()),
                  ),
                  if (_isReset) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _passwordController,
                      obscureText: true,
                      autofillHints: const [AutofillHints.newPassword],
                      decoration: const InputDecoration(labelText: 'Nové heslo', border: OutlineInputBorder()),
                    ),
                  ],
                  const SizedBox(height: 20),
                  ElevatedButton(
                    onPressed: _isBusy ? null : _submit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.orange,
                      minimumSize: const Size.fromHeight(45),
                    ),
                    child: Text(
                      _isReset ? 'Uložit heslo a přihlásit se' : 'Potvrdit',
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                  TextButton(
                    onPressed: _isBusy || _codeVerified ? null : _resend,
                    child: const Text('Poslat nový kód'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
