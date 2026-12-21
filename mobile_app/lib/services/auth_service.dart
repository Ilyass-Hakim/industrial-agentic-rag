import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_config.dart';

/// A visitor account, stored by Supabase Auth.
class UserAccount {
  const UserAccount({
    required this.id,
    required this.name,
    required this.email,
    this.avatarUrl,
    this.role = 'operator',
  });

  static const roleLabels = {
    'operator': 'Opérateur',
    'technician': 'Technicien de maintenance',
    'safety_manager': 'Responsable sécurité',
  };

  factory UserAccount.fromUser(User user) {
    final email = user.email ?? '';
    final name = (user.userMetadata?['name'] as String?)?.trim() ?? '';
    return UserAccount(
      id: user.id,
      name: name.isEmpty ? email.split('@').first : name,
      email: email,
      avatarUrl: user.userMetadata?['avatar_url'] as String?,
      role: roleLabels.containsKey(user.appMetadata['role']) ? user.appMetadata['role'] as String : 'operator',
    );
  }

  final String id;
  final String name;
  final String email;
  final String? avatarUrl;

  /// The SmartPlant role, set by an administrator in Supabase: operator, technician or safety_manager.
  final String role;

  String get roleLabel => roleLabels[role]!;

  String get firstName => name.split(' ').first;

  String get initials {
    final parts = name.trim().split(RegExp(r'\s+')).where((part) => part.isNotEmpty);
    return parts.take(2).map((part) => part[0].toUpperCase()).join();
  }
}

/// Sign-up, sign-in and profile with Supabase Auth. Supabase keeps the session on
/// the device, so the visitor stays signed in between launches.
class AuthService extends ChangeNotifier {
  StreamSubscription<AuthState>? _subscription;
  UserAccount? _currentUser;
  bool _recoveringPassword = false;

  static const _offline = 'Impossible de joindre le serveur. Vérifiez votre connexion Internet.';
  static const _avatars = 'avatars';

  GoTrueClient get _auth => Supabase.instance.client.auth;

  UserAccount? get currentUser => _currentUser;
  bool get isSignedIn => _currentUser != null;

  /// True once a password reset link is opened, until the new password is saved.
  bool get recoveringPassword => _recoveringPassword;

  /// Follows the Supabase session from now on.
  void start() {
    _setUser(_auth.currentUser);
    _subscription ??= _auth.onAuthStateChange.listen(
      (state) {
        if (state.event == AuthChangeEvent.passwordRecovery) _recoveringPassword = true;
        if (state.event == AuthChangeEvent.signedOut) _recoveringPassword = false;
        _setUser(state.session?.user);
      },
      onError: (Object error) => debugPrint('Auth state error: $error'),
    );
  }

  void _setUser(User? user) {
    _currentUser = user == null ? null : UserAccount.fromUser(user);
    notifyListeners();
  }

  /// Creates an account and signs in. Returns an error message, or null.
  Future<String?> register({
    required String name,
    required String email,
    required String password,
  }) {
    return _run(() async {
      final response = await _auth.signUp(
        email: email.trim(),
        password: password,
        data: {'name': name.trim()},
      );
      if (response.session == null) {
        return 'Compte créé. Confirmez votre adresse e-mail, puis connectez-vous.';
      }
      return null;
    });
  }

  /// Returns an error message, or null when signed in.
  Future<String?> signIn({required String email, required String password}) {
    return _run(() async {
      await _auth.signInWithPassword(email: email.trim(), password: password);
      return null;
    });
  }

  Future<void> signOut() async {
    try {
      await _auth.signOut();
    } catch (error) {
      debugPrint('Sign out failed: $error');
    }
  }

  /// Returns an error message, or null when the name is saved.
  Future<String?> updateName(String name) {
    return _run(() async {
      final response = await _auth.updateUser(UserAttributes(data: {'name': name.trim()}));
      _setUser(response.user);
      return null;
    });
  }

  /// Saves a new profile photo in Supabase Storage and links it to the account.
  Future<String?> updateAvatar(Uint8List bytes, String contentType) {
    return _run(() async {
      final user = _auth.currentUser;
      if (user == null) return 'Connectez-vous pour changer votre photo.';
      final bucket = Supabase.instance.client.storage.from(_avatars);
      final path = '${user.id}/avatar';
      await bucket.uploadBinary(
        path,
        bytes,
        fileOptions: FileOptions(contentType: contentType, upsert: true),
      );
      final url = '${bucket.getPublicUrl(path)}?v=${DateTime.now().millisecondsSinceEpoch}';
      final response = await _auth.updateUser(UserAttributes(data: {'avatar_url': url}));
      _setUser(response.user);
      return null;
    });
  }

  /// Deletes the profile photo.
  Future<String?> removeAvatar() {
    return _run(() async {
      final user = _auth.currentUser;
      if (user == null) return null;
      await Supabase.instance.client.storage.from(_avatars).remove(['${user.id}/avatar']);
      final response = await _auth.updateUser(UserAttributes(data: {'avatar_url': null}));
      _setUser(response.user);
      return null;
    });
  }

  /// Sends an e-mail with a link to choose a new password.
  Future<String?> sendPasswordReset(String email) {
    return _run(() async {
      await _auth.resetPasswordForEmail(
        email.trim(),
        redirectTo: kIsWeb ? Uri.base.origin : SupabaseConfig.passwordResetLink,
      );
      return null;
    });
  }

  /// Saves the new password chosen after opening a reset link.
  Future<String?> setNewPassword(String password) {
    return _run(() async {
      await _auth.updateUser(UserAttributes(password: password));
      _recoveringPassword = false;
      notifyListeners();
      return null;
    });
  }

  Future<String?> _run(Future<String?> Function() request) async {
    try {
      return await request();
    } on AuthException catch (error) {
      return _describe(error);
    } on StorageException catch (error) {
      debugPrint('Storage request failed: $error');
      return "La photo n'a pas pu être enregistrée : ${error.message}";
    } catch (error) {
      debugPrint('Auth request failed: $error');
      return _offline;
    }
  }

  static String _describe(AuthException error) {
    if (error is AuthRetryableFetchException) return _offline;
    return switch (error.code) {
      'invalid_credentials' => 'E-mail ou mot de passe incorrect',
      'email_not_confirmed' => "Confirmez d'abord votre adresse e-mail",
      'user_already_exists' || 'email_exists' => 'Un compte existe déjà avec cette adresse e-mail',
      'weak_password' => 'Mot de passe trop faible : au moins 6 caractères',
      'same_password' => "Choisissez un mot de passe différent de l'ancien",
      'email_address_invalid' || 'validation_failed' => 'Adresse e-mail invalide',
      'over_request_rate_limit' || 'over_email_send_rate_limit' =>
        'Trop de tentatives. Réessayez dans quelques minutes.',
      'signup_disabled' => 'Les inscriptions sont fermées pour le moment',
      _ => error.message,
    };
  }
}

final authService = AuthService();
