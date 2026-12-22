import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nfc_manager/nfc_manager.dart';
import 'package:nfc_manager/nfc_manager_android.dart';

import '../data/assistants.dart';
import '../navigation.dart';
import '../services/equipment_registry.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/equipment_dialog.dart';

/// Reads the NFC tag held against an Android phone: any card or sticker works.
/// A tag linked to an equipment identifies it at the next read.
class NfcPage extends StatefulWidget {
  const NfcPage({super.key, this.picking = false});

  /// True when opened by a conversation: choosing the equipment returns its identifier.
  final bool picking;

  @override
  State<NfcPage> createState() => _NfcPageState();
}

class _NfcPageState extends State<NfcPage> {
  bool _ready = false;
  bool _checking = true;
  String? _tagId;
  List<String> _technologies = [];

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    if (_ready) NfcManager.instance.stopSession().ignore();
    super.dispose();
  }

  Future<void> _start() async {
    var ready = false;
    if (_android) {
      try {
        ready = await NfcManager.instance.checkAvailability() == NfcAvailability.enabled;
        if (ready && mounted) {
          await NfcManager.instance.startSession(
            pollingOptions: {NfcPollingOption.iso14443, NfcPollingOption.iso15693, NfcPollingOption.iso18092},
            onDiscovered: (tag) async => _read(tag),
          );
        }
      } catch (error) {
        debugPrint('NFC session failed: $error');
        ready = false;
      }
    }
    if (!mounted) {
      if (ready) NfcManager.instance.stopSession().ignore();
      return;
    }
    setState(() {
      _ready = ready;
      _checking = false;
    });
  }

  void _retry() {
    setState(() => _checking = true);
    _start();
  }

  void _read(NfcTag tag) {
    final data = NfcTagAndroid.from(tag);
    if (data == null || !mounted) return;
    setState(() {
      _tagId = data.id.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(':').toUpperCase();
      _technologies = [for (final technology in data.techList) technology.split('.').last];
    });
  }

  Future<void> _link(String tagId) async {
    final id = await askEquipmentId(context, title: 'Associer à un équipement');
    if (id != null) await equipmentRegistry.linkTag(tagId, id);
  }

  void _use(String equipment) {
    if (widget.picking) {
      Navigator.pop(context, equipment);
    } else {
      openChat(context, Assistant.maintidoc, draft: 'Équipement $equipment : ');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tagId = _tagId;
    return Scaffold(
      appBar: AppBar(title: const Text('NFC')),
      body: _checking
          ? const Center(child: CircularProgressIndicator())
          : !_ready
              ? _unavailable()
              : tagId == null
                  ? const EmptyState(
                      icon: Icons.nfc_rounded,
                      title: 'Approchez une étiquette',
                      message: "Tenez le dos du téléphone contre l'étiquette de l'équipement, "
                          "ou contre n'importe quelle carte sans contact.",
                    )
                  : _tag(tagId),
    );
  }

  Widget _unavailable() {
    return EmptyState(
      icon: Icons.nfc_rounded,
      title: 'NFC indisponible',
      message: _android
          ? 'Activez le NFC dans les réglages du téléphone, puis réessayez.'
          : 'La lecture des étiquettes fonctionne sur un téléphone Android équipé du NFC.',
      action: _android ? OutlinedButton(onPressed: _retry, child: const Text('Réessayer')) : null,
    );
  }

  Widget _tag(String tagId) {
    final c = context.colors;
    return ListenableBuilder(
      listenable: equipmentRegistry,
      builder: (context, _) {
        final equipment = equipmentRegistry.byTag(tagId);
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(equipment ?? 'Étiquette inconnue', style: condensed(28, weight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Text('Identifiant $tagId', style: mono(size: 13.5, color: c.muted)),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [for (final technology in _technologies) Tag(technology)],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (equipment != null) ...[
              AccentButton(
                label: 'Interroger MaintiDoc',
                icon: Icons.build_outlined,
                onPressed: () => _use(equipment),
              ),
              const SizedBox(height: 10),
            ],
            OutlinedButton(
              onPressed: () => _link(tagId),
              child: Text(equipment == null ? 'Associer à un équipement' : "Changer d'équipement"),
            ),
            const SizedBox(height: 16),
            Text(
              'Approchez une autre étiquette pour la lire.',
              textAlign: TextAlign.center,
              style: TextStyle(color: c.muted),
            ),
          ],
        );
      },
    );
  }
}
