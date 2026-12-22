import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How this device recognizes the plant's equipment: the NFC tags and Bluetooth
/// devices linked to each one, and its place on the map. Saved on the device.
class EquipmentRegistry extends ChangeNotifier {
  static const _key = 'equipment_registry';

  late SharedPreferences _prefs;
  final Map<String, String> _tags = {};
  final Map<String, String> _beacons = {};
  final Map<String, LatLng> _places = {};

  Map<String, LatLng> get places => Map.unmodifiable(_places);

  /// The equipment linked to an NFC tag, or null.
  String? byTag(String tagId) => _tags[tagId];

  /// The equipment linked to a Bluetooth device, or null.
  String? byBeacon(String deviceId) => _beacons[deviceId];

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final saved = _prefs.getString(_key);
    if (saved == null) return;
    try {
      final data = jsonDecode(saved) as Map<String, dynamic>;
      _tags.addAll((data['tags'] as Map<String, dynamic>).cast<String, String>());
      _beacons.addAll((data['beacons'] as Map<String, dynamic>).cast<String, String>());
      for (final entry in (data['places'] as Map<String, dynamic>).entries) {
        final point = entry.value as List<dynamic>;
        _places[entry.key] = LatLng((point[0] as num).toDouble(), (point[1] as num).toDouble());
      }
    } catch (error) {
      debugPrint('Equipment registry not readable: $error');
    }
  }

  Future<void> linkTag(String tagId, String equipmentId) {
    _tags[tagId] = equipmentId;
    return _save();
  }

  Future<void> linkBeacon(String deviceId, String equipmentId) {
    _beacons[deviceId] = equipmentId;
    return _save();
  }

  Future<void> place(String equipmentId, LatLng point) {
    _places[equipmentId] = point;
    return _save();
  }

  Future<void> removePlace(String equipmentId) {
    _places.remove(equipmentId);
    return _save();
  }

  Future<void> _save() async {
    notifyListeners();
    await _prefs.setString(
      _key,
      jsonEncode({
        'tags': _tags,
        'beacons': _beacons,
        'places': {
          for (final entry in _places.entries) entry.key: [entry.value.latitude, entry.value.longitude],
        },
      }),
    );
  }
}

final equipmentRegistry = EquipmentRegistry();
