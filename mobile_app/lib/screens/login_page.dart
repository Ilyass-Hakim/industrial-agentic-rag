import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/robot_cell.dart';
import 'register_page.dart';

/// Validators shared by the login and register screens.
String? validateEmail(String? value) {
  if (value == null || value.trim().isEmpty) return 'Saisissez votre adresse e-mail';
  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value.trim())) {
    return 'Adresse e-mail invalide';
  }
  return null;
}

String? validatePassword(String? value) {
  if (value == null || value.isEmpty) return 'Saisissez votre mot de passe';
  if (value.length < 6) return 'Au moins 6 caractères';
  return null;
}

/// A form error, shown in a soft red box.
class FormError extends StatelessWidget {
  const FormError(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.danger.withValues(alpha: 0.1),
        border: Border(left: BorderSide(color: c.danger, width: 5)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: c.danger, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(message, style: TextStyle(color: c.danger))),
        ],
      ),
    );
  }
}

/// The layout shared by the sign-in screens: the robot cell, a title and the
/// form. On large screens the robot sits on a black panel under hazard tape on
/// the left, and the form on the right.
class AuthLayout extends StatelessWidget {
  const AuthLayout({
    super.key,
    required this.title,
    required this.subtitle,
    required this.children,
    this.stageHeight = 220,
    this.onBack,
  });

  final String title;
  final String subtitle;
  final List<Widget> children;

  /// Height of the robot cell on phones.
  final double stageHeight;

  /// Shows a back button when set.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final back = onBack == null
        ? null
        : IconButton(tooltip: 'Retour', onPressed: onBack, icon: const Icon(Icons.arrow_back_rounded));
    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: display(48)),
        const SizedBox(height: 10),
        Text(subtitle, style: TextStyle(fontSize: 15.5, color: c.muted, height: 1.4)),
        const SizedBox(height: 26),
        ...children,
      ],
    );
    Widget stage({required Color frame, bool readout = true}) => Container(
          decoration: BoxDecoration(
            color: c.background,
            border: Border.all(color: frame, width: 3),
          ),
          child: RobotCell(showReadout: readout),
        );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 900) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ColoredBox(
                  color: AppPalette.sidebar,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const HazardStripe(),
                      Expanded(
                        child: SafeArea(
                          right: false,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(44, 32, 44, 44),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const BrandMark(size: 38),
                                    const SizedBox(width: 12),
                                    Text(
                                      'SmartPlant',
                                      style: condensed(28, weight: FontWeight.w800, color: AppPalette.onSidebar),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 32),
                                Expanded(child: stage(frame: AppPalette.onSidebar)),
                                const SizedBox(height: 28),
                                Text(
                                  "Sécurité et maintenance : deux assistants IA qui lisent les documents de l'usine "
                                  'et citent leurs sources.',
                                  style: condensed(24, weight: FontWeight.w600, color: AppPalette.onSidebar),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: SafeArea(
                  left: false,
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(40),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (back != null) Align(alignment: Alignment.centerLeft, child: back),
                            form,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        }

        return SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        if (back != null) ...[back, const SizedBox(width: 4)],
                        const BrandMark(size: 30),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SizedBox(height: stageHeight, child: stage(frame: c.edge, readout: false)),
                    const SizedBox(height: 22),
                    form,
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _showPassword = false;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final error = await authService.signIn(email: _email.text, password: _password.text);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = error;
    });
  }

  Future<void> _forgotPassword() async {
    final address = TextEditingController(text: _email.text.trim());
    final email = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mot de passe oublié'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Vous recevrez un lien pour choisir un nouveau mot de passe.',
              style: TextStyle(color: context.colors.textSoft, height: 1.4),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: address,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
              decoration: fieldDecoration('Adresse e-mail', Icons.mail_outline),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            style: TextButton.styleFrom(foregroundColor: context.colors.muted),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, address.text.trim()),
            child: const Text('Envoyer le lien'),
          ),
        ],
      ),
    );
    if (email == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final invalid = validateEmail(email);
    if (invalid != null) {
      messenger.showSnackBar(SnackBar(content: Text(invalid)));
      return;
    }
    final error = await authService.sendPasswordReset(email);
    messenger.showSnackBar(SnackBar(content: Text(error ?? 'Lien envoyé à $email')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Form(
        key: _formKey,
        child: AuthLayout(
          title: 'SmartPlant',
          subtitle: 'Connectez-vous pour interroger SafeDoc et MaintiDoc.',
          children: [
            if (_error != null) FormError(_error!),
            TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              textInputAction: TextInputAction.next,
              decoration: fieldDecoration('Adresse e-mail', Icons.mail_outline),
              validator: validateEmail,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _password,
              obscureText: !_showPassword,
              autofillHints: const [AutofillHints.password],
              onFieldSubmitted: (_) => _submit(),
              decoration: fieldDecoration(
                'Mot de passe',
                Icons.lock_outline,
                suffix: IconButton(
                  tooltip: _showPassword ? 'Masquer' : 'Afficher',
                  icon: Icon(_showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                  onPressed: () => setState(() => _showPassword = !_showPassword),
                ),
              ),
              validator: validatePassword,
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _loading ? null : _forgotPassword,
                child: const Text('Mot de passe oublié ?'),
              ),
            ),
            const SizedBox(height: 8),
            AccentButton(label: 'Se connecter', loading: _loading, onPressed: _submit),
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Pas encore de compte ?', style: TextStyle(color: context.colors.muted)),
                TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(builder: (_) => const RegisterPage()),
                  ),
                  child: const Text('Créer un compte'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
