import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../widgets/common.dart';
import 'login_page.dart';

/// Opened by the password reset link: the visitor chooses a new password.
class NewPasswordPage extends StatefulWidget {
  const NewPasswordPage({super.key});

  @override
  State<NewPasswordPage> createState() => _NewPasswordPageState();
}

class _NewPasswordPageState extends State<NewPasswordPage> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  bool _showPassword = false;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    final error = await authService.setNewPassword(_password.text);
    if (error == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Mot de passe modifié')));
      return;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Form(
        key: _formKey,
        child: AuthLayout(
          stageHeight: 170,
          title: 'Nouveau mot de passe',
          subtitle: 'Choisissez le mot de passe de votre compte.',
          children: [
            if (_error != null) FormError(_error!),
            TextFormField(
              controller: _password,
              obscureText: !_showPassword,
              autofillHints: const [AutofillHints.newPassword],
              textInputAction: TextInputAction.next,
              decoration: fieldDecoration(
                'Nouveau mot de passe',
                Icons.lock_outline,
                suffix: IconButton(
                  tooltip: _showPassword ? 'Masquer' : 'Afficher',
                  icon: Icon(_showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                  onPressed: () => setState(() => _showPassword = !_showPassword),
                ),
              ),
              validator: validatePassword,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _confirmation,
              obscureText: !_showPassword,
              onFieldSubmitted: (_) => _submit(),
              decoration: fieldDecoration('Confirmer le mot de passe', Icons.lock_outline),
              validator: (value) =>
                  value != _password.text ? 'Les mots de passe ne correspondent pas' : null,
            ),
            const SizedBox(height: 22),
            AccentButton(label: 'Enregistrer le mot de passe', loading: _loading, onPressed: _submit),
            const SizedBox(height: 10),
            Center(
              child: TextButton(
                onPressed: authService.signOut,
                child: const Text('Annuler'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
