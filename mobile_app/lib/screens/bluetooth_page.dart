import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../data/assistants.dart';
import '../navigation.dart';
import '../services/equipment_registry.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/equipment_dialog.dart';

/// The Bluetooth Low Energy devices around, those with a name first, then the closest. Each one can be
/// linked to an equipment, which is then recognized when the user is near it.
class BluetoothPage extends StatefulWidget {
  const BluetoothPage({super.key, this.picking = false});

  /// True when opened by a conversation: choosing an equipment returns its identifier.
  final bool picking;

  @override
  State<BluetoothPage> createState() => _BluetoothPageState();
}

class _BluetoothPageState extends State<BluetoothPage> {
  /// Bluetooth company identifiers, to describe the devices that hide their name.
  static const _makers = {
    0x0006: 'Microsoft',
    0x004C: 'Apple',
    0x0057: 'Harman',
    0x0059: 'Nordic',
    0x0075: 'Samsung',
    0x0087: 'Garmin',
    0x009E: 'Bose',
    0x00E0: 'Google',
    0x012D: 'Sony',
    0x0157: 'Huami',
    0x027D: 'Huawei',
    0x038F: 'Xiaomi',
  };

  StreamSubscription<List<ScanResult>>? _results;
  StreamSubscription<bool>? _state;
  List<ScanResult> _devices = [];
  bool _scanning = false;
  bool _scanned = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) _scan();
  }

  @override
  void dispose() {
    _results?.cancel();
    _state?.cancel();
    if (_scanning) FlutterBluePlus.stopScan().ignore();
    super.dispose();
  }

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _error = null;
      _devices = [];
    });
    try {
      if (!await FlutterBluePlus.isSupported) {
        _fail("Le Bluetooth n'est pas disponible sur cet appareil.");
        return;
      }
      if (!kIsWeb) {
        final adapter = await FlutterBluePlus.adapterState
            .where((state) => state != BluetoothAdapterState.unknown)
            .first
            .timeout(const Duration(seconds: 5));
        if (adapter != BluetoothAdapterState.on) {
          if (defaultTargetPlatform != TargetPlatform.android) {
            _fail('Activez le Bluetooth, puis relancez la recherche.');
            return;
          }
          await FlutterBluePlus.turnOn();
        }
      }
      if (!mounted) return;
      await _results?.cancel();
      _results = FlutterBluePlus.onScanResults.listen(_show, onError: (Object error) => _fail(_reason(error)));
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 15));
      if (!mounted) {
        await FlutterBluePlus.stopScan();
        return;
      }
      await _state?.cancel();
      _state = FlutterBluePlus.isScanning.listen((scanning) {
        if (!scanning && mounted) {
          setState(() {
            _scanning = false;
            _scanned = true;
          });
        }
      });
    } catch (error) {
      _fail(_reason(error));
    }
  }

  String _reason(Object error) {
    debugPrint('Bluetooth scan failed: $error');
    return kIsWeb
        ? 'Aucun appareil choisi, ou Bluetooth bloqué par le navigateur.'
        : "La recherche a échoué. Activez le Bluetooth et autorisez l'accès aux appareils à proximité.";
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _scanning = false;
      _error = message;
    });
  }

  void _show(List<ScanResult> results) {
    if (!mounted) return;
    final sorted = [...results]..sort((a, b) {
        final named = (_ownName(a).isEmpty ? 1 : 0).compareTo(_ownName(b).isEmpty ? 1 : 0);
        return named != 0 ? named : b.rssi.compareTo(a.rssi);
      });
    setState(() => _devices = sorted);
  }

  /// The name the device broadcasts, empty when it hides it.
  String _ownName(ScanResult result) {
    final advertised = result.advertisementData.advName;
    return advertised.isNotEmpty ? advertised : result.device.platformName;
  }

  /// Its name, or else its maker and the end of its address.
  String _name(ScanResult result) {
    final name = _ownName(result);
    if (name.isNotEmpty) return name;
    final id = result.device.remoteId.str;
    final end = id.length > 5 ? id.substring(id.length - 5) : id;
    for (final company in result.advertisementData.manufacturerData.keys) {
      final maker = _makers[company];
      if (maker != null) return 'Appareil $maker ($end)';
    }
    return 'Appareil sans nom ($end)';
  }

  String _distance(int rssi) => switch (rssi) {
        >= 0 => 'Signal non mesuré',
        >= -60 => 'Très proche ($rssi dBm)',
        >= -80 => 'Proche ($rssi dBm)',
        _ => 'Éloigné ($rssi dBm)',
      };

  Future<void> _open(ScanResult result) async {
    final deviceId = result.device.remoteId.str;
    var equipment = equipmentRegistry.byBeacon(deviceId);
    if (equipment == null) {
      equipment = await askEquipmentId(context, title: 'Associer à un équipement');
      if (equipment == null) return;
      await equipmentRegistry.linkBeacon(deviceId, equipment);
      if (!mounted) return;
      if (!widget.picking) return;
    }
    if (widget.picking) {
      Navigator.pop(context, equipment);
    } else {
      openChat(context, Assistant.maintidoc, draft: 'Équipement $equipment : ');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final error = _error;
    return Scaffold(
      appBar: AppBar(title: const Text('Bluetooth')),
      body: ListenableBuilder(
        listenable: equipmentRegistry,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          children: [
            Text(
              'Appareils Bluetooth à proximité. Certains masquent leur nom. Associez-en un à un équipement : '
              "il sera reconnu dès que vous serez à côté.",
              style: TextStyle(fontSize: 15, color: c.muted, height: 1.4),
            ),
            const SizedBox(height: 16),
            AccentButton(
              label: _scanning ? 'Recherche en cours…' : 'Rechercher',
              icon: Icons.bluetooth_searching,
              onPressed: _scanning ? null : _scan,
            ),
            if (_scanning) ...[const SizedBox(height: 10), const LinearProgressIndicator()],
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Text(error, style: TextStyle(color: c.danger, height: 1.4)),
              ),
            if (_scanned && !_scanning && error == null && _devices.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Text('Aucun appareil détecté.', style: TextStyle(color: c.muted)),
              ),
            const SizedBox(height: 16),
            for (final result in _devices)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _device(result),
              ),
          ],
        ),
      ),
    );
  }

  Widget _device(ScanResult result) {
    final c = context.colors;
    final equipment = equipmentRegistry.byBeacon(result.device.remoteId.str);
    return Panel(
      thin: equipment == null,
      padding: const EdgeInsets.all(12),
      onTap: () => _open(result),
      child: Row(
        children: [
          Icon(equipment == null ? Icons.bluetooth : Icons.precision_manufacturing_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(equipment ?? _name(result), style: condensed(18)),
                const SizedBox(height: 2),
                Text(
                  equipment == null ? _distance(result.rssi) : '${_name(result)}, ${_distance(result.rssi)}',
                  style: TextStyle(fontSize: 13, color: c.muted),
                ),
              ],
            ),
          ),
          Tag(equipment == null ? 'Associer' : 'Interroger', highlight: equipment != null),
        ],
      ),
    );
  }
}
