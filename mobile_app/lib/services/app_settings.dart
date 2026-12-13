import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

/// User preferences saved on the device: the theme and the chatbot server address.
class AppSettings extends ChangeNotifier {
  static const _serverKey = 'server_url';
  static const _themeKey = 'theme_mode';

  late SharedPreferences _prefs;
  String? _serverUrl;
  ThemeMode _themeMode = ThemeMode.system;

  /// Light, dark, or the one chosen by the system.
  ThemeMode get themeMode => _themeMode;

  /// Address of the chatbot API: the saved one, or the default one.
  String get serverUrl => _serverUrl ?? defaultServerUrl;
  bool get usesDefaultServer => _serverUrl == null;

  /// The Android emulator reaches the computer at 10.0.2.2;
  /// the web and desktop versions use localhost.
  static String get defaultServerUrl =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? 'http://10.0.2.2:8000'
          : 'http://localhost:8000';

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _serverUrl = _prefs.getString(_serverKey);
    final theme = _prefs.getString(_themeKey);
    _themeMode = ThemeMode.values.firstWhere((mode) => mode.name == theme, orElse: () => ThemeMode.system);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (mode == _themeMode) return;
    _themeMode = mode;
    notifyListeners();
    await _prefs.setString(_themeKey, mode.name);
  }

  /// Saves a custom server address; an empty value restores the default one.
  Future<void> setServerUrl(String? url) async {
    var value = url?.trim() ?? '';
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    if (value.isEmpty) {
      _serverUrl = null;
      await _prefs.remove(_serverKey);
    } else {
      _serverUrl = value;
      await _prefs.setString(_serverKey, value);
    }
    notifyListeners();
  }
}

final appSettings = AppSettings();
