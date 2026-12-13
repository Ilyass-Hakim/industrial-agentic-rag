import 'package:flutter/material.dart';

import '../services/app_settings.dart';
import '../services/chat_api.dart';
import '../services/chat_history.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Theme, server address and saved data.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final _server = TextEditingController(
    text: appSettings.usesDefaultServer ? '' : appSettings.serverUrl,
  );
  bool _testing = false;
  bool? _reachable;

  @override
  void dispose() {
    _server.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    await appSettings.setServerUrl(_server.text);
    if (!mounted) return;
    setState(() => _reachable = null);
    messenger.showSnackBar(const SnackBar(content: Text('Adresse du serveur enregistrée')));
  }

  Future<void> _reset() async {
    _server.clear();
    await appSettings.setServerUrl(null);
    if (!mounted) return;
    setState(() => _reachable = null);
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _reachable = null;
    });
    var url = _server.text.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    final reachable = await ChatApi.isReachable(url.isEmpty ? AppSettings.defaultServerUrl : url);
    if (!mounted) return;
    setState(() {
      _testing = false;
      _reachable = reachable;
    });
  }

  Future<void> _clearHistory() async {
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await confirm(
      context,
      title: "Effacer l'historique ?",
      message: 'Toutes vos conversations seront supprimées.',
      action: 'Effacer',
      destructive: true,
    );
    if (!confirmed) return;
    await chatHistory.clear();
    messenger.showSnackBar(const SnackBar(content: Text('Historique effacé')));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final muted = TextStyle(fontSize: 14.5, color: c.muted, height: 1.45);

    return Scaffold(
      appBar: AppBar(title: const Text('Paramètres')),
      body: ListenableBuilder(
        listenable: appSettings,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          children: [
            const SectionHeader(title: 'Apparence'),
            Text("Thème clair, sombre, ou celui de l'appareil.", style: muted),
            const SizedBox(height: 14),
            const Align(alignment: Alignment.centerLeft, child: ThemeModeSelector()),
            const SizedBox(height: 30),
            const SectionHeader(title: 'Serveur des assistants'),
            Text(
              "L'adresse de l'API SmartPlant. Sur un vrai téléphone, utilisez l'adresse "
              'IP de votre PC sur le Wi-Fi, par exemple http://192.168.1.20:8000.',
              style: muted,
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _server,
              keyboardType: TextInputType.url,
              style: mono(size: 14),
              decoration: fieldDecoration(
                'Adresse du serveur',
                Icons.dns_outlined,
                hint: AppSettings.defaultServerUrl,
              ),
            ),
            const SizedBox(height: 8),
            Text.rich(
              TextSpan(children: [
                const TextSpan(text: 'Adresse utilisée : '),
                TextSpan(text: appSettings.serverUrl, style: mono(size: 12.5, color: c.textSoft)),
              ]),
              style: TextStyle(fontSize: 13, color: c.muted),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(onPressed: _save, child: const Text('Enregistrer')),
                OutlinedButton(
                  onPressed: _testing ? null : _test,
                  child: _testing
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Tester'),
                ),
                TextButton(onPressed: _reset, child: const Text('Par défaut')),
              ],
            ),
            if (_reachable != null)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Row(
                  children: [
                    Icon(
                      _reachable! ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                      color: _reachable! ? AppPalette.safe : c.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _reachable! ? 'Le serveur répond.' : 'Le serveur ne répond pas à cette adresse.',
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 30),
            const SectionHeader(title: 'Données'),
            Panel(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: const Text("Effacer l'historique"),
                subtitle: Text('Supprime toutes vos conversations', style: TextStyle(color: c.muted)),
                onTap: _clearHistory,
              ),
            ),
            const SizedBox(height: 30),
            const SectionHeader(title: "L'application"),
            Panel(
              child: Row(
                children: [
                  const BrandMark(size: 30),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('SmartPlant', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        Text('version 1.0.0, Flutter', style: mono(size: 12, color: c.muted)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
