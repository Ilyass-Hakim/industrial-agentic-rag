import 'package:flutter/material.dart';

import 'screens/home_shell.dart';
import 'screens/login_page.dart';
import 'screens/new_password_page.dart';
import 'services/app_settings.dart';
import 'services/auth_service.dart';
import 'theme/app_theme.dart';

class SmartPlantApp extends StatelessWidget {
  const SmartPlantApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appSettings,
      builder: (context, _) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'SmartPlant',
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: appSettings.themeMode,
        home: const AuthGate(),
      ),
    );
  }
}

/// Shows the login screen or the app, depending on whether someone is signed in.
/// Signing in or out switches screens automatically, so the back button can
/// never return to the login screen.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: authService,
      builder: (context, _) {
        if (authService.recoveringPassword) return const NewPasswordPage();
        return authService.isSignedIn ? const HomeShell() : const LoginPage();
      },
    );
  }
}
