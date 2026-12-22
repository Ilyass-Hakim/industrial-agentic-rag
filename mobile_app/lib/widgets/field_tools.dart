import 'package:flutter/material.dart';

import '../data/assistants.dart';
import '../navigation.dart';
import '../screens/bluetooth_page.dart';
import '../screens/chat_page.dart';
import '../screens/map_page.dart';
import '../screens/nfc_page.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// What the device brings to the assistants: voice, camera, position, map, Bluetooth and NFC.
class FieldTools extends StatelessWidget {
  const FieldTools({super.key});

  @override
  Widget build(BuildContext context) {
    final tools = <(IconData, String, String, VoidCallback)>[
      (
        Icons.mic_none_rounded,
        'Micro',
        'Dicter une question',
        () => openChat(context, Assistant.maintidoc, start: ChatStart.voice),
      ),
      (
        Icons.photo_camera_outlined,
        'Caméra',
        'Photographier une étiquette',
        () => openChat(context, Assistant.safedoc, start: ChatStart.photo),
      ),
      (
        Icons.my_location,
        'GPS',
        'Situer un incident',
        () => openChat(context, Assistant.safedoc, start: ChatStart.position),
      ),
      (Icons.map_outlined, 'Carte', 'Équipements et lieux', () => openPage<void>(context, const MapPage())),
      (Icons.bluetooth, 'Bluetooth', 'Équipements proches', () => openPage<void>(context, const BluetoothPage())),
      (Icons.nfc_rounded, 'NFC', 'Lire une étiquette', () => openPage<void>(context, const NfcPage())),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 640 ? 3 : 2;
        final width = (constraints.maxWidth - 10 * (columns - 1)) / columns;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final (icon, title, detail, open) in tools)
              SizedBox(
                width: width,
                child: Panel(
                  padding: const EdgeInsets.all(12),
                  onTap: open,
                  child: Row(
                    children: [
                      Icon(icon, size: 26),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title, style: condensed(18)),
                            Text(
                              detail,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, color: context.colors.muted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
