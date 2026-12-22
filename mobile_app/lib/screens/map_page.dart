import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/assistants.dart';
import '../navigation.dart';
import '../services/device_location.dart';
import '../services/equipment_registry.dart';
import '../theme/app_theme.dart';
import '../widgets/equipment_dialog.dart';

/// A world map (OpenStreetMap) with the GPS position of the device, a place
/// search and the equipment placed by the user with a long press.
class MapPage extends StatefulWidget {
  const MapPage({super.key});

  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> {
  static const _casablanca = LatLng(33.5731, -7.5898);
  static const _package = 'com.ilyasshakim.smartplant';

  final _map = MapController();
  final _search = TextEditingController();
  Position? _position;
  LatLng? _found;
  bool _locating = false;
  bool _searching = false;

  @override
  void dispose() {
    _search.dispose();
    _map.dispose();
    super.dispose();
  }

  void _tell(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _locate() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final position = await currentPosition();
      if (!mounted) return;
      setState(() => _position = position);
      _map.move(LatLng(position.latitude, position.longitude), 16);
    } on LocationException catch (error) {
      if (mounted) _tell(error.message);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _find() async {
    final query = _search.text.trim();
    if (query.isEmpty || _searching) return;
    FocusScope.of(context).unfocus();
    setState(() => _searching = true);
    try {
      final response = await http.get(
        Uri.https('nominatim.openstreetmap.org', '/search', {
          'q': query,
          'format': 'jsonv2',
          'limit': '1',
          'accept-language': 'fr',
        }),
        headers: kIsWeb ? null : {'User-Agent': _package},
      ).timeout(const Duration(seconds: 15));
      if (!mounted) return;
      final results = response.statusCode == 200 ? jsonDecode(response.body) as List<dynamic> : const <dynamic>[];
      if (results.isEmpty) {
        _tell('Lieu introuvable : $query');
        return;
      }
      final place = results.first as Map<String, dynamic>;
      final point = LatLng(double.parse('${place['lat']}'), double.parse('${place['lon']}'));
      setState(() => _found = point);
      _map.move(point, 15);
    } catch (error) {
      debugPrint('Place search failed: $error');
      if (mounted) _tell('La recherche a échoué. Vérifiez votre connexion internet.');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _placeEquipment(LatLng point) async {
    final id = await askEquipmentId(context, title: 'Placer un équipement ici');
    if (id != null) await equipmentRegistry.place(id, point);
  }

  Future<void> _directions(LatLng point) async {
    final url = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '${point.latitude},${point.longitude}',
    });
    final opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!opened && mounted) _tell("Impossible d'ouvrir l'itinéraire.");
  }

  void _showEquipment(String id, LatLng point) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(id, style: condensed(24, weight: FontWeight.w800)),
              subtitle: Text(formatCoordinates(point.latitude, point.longitude)),
            ),
            ListTile(
              leading: const Icon(Icons.build_outlined),
              title: const Text('Interroger MaintiDoc'),
              onTap: () {
                Navigator.pop(sheet);
                openChat(context, Assistant.maintidoc, draft: 'Équipement $id : ');
              },
            ),
            ListTile(
              leading: const Icon(Icons.directions_outlined),
              title: const Text('Itinéraire'),
              onTap: () {
                Navigator.pop(sheet);
                _directions(point);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Retirer de la carte'),
              onTap: () {
                Navigator.pop(sheet);
                equipmentRegistry.removePlace(id);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Carte')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
            child: TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _find(),
              decoration: InputDecoration(
                hintText: 'Rechercher une ville, une adresse, un lieu',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: IconButton(
                  tooltip: 'Rechercher',
                  icon: Icon(_searching ? Icons.hourglass_empty_rounded : Icons.arrow_forward_rounded),
                  onPressed: _find,
                ),
              ),
            ),
          ),
          Expanded(child: _mapView()),
          _positionBar(),
        ],
      ),
    );
  }

  Widget _mapView() {
    return ListenableBuilder(
      listenable: equipmentRegistry,
      builder: (context, _) {
        final position = _position;
        final found = _found;
        return Stack(
          children: [
            FlutterMap(
              mapController: _map,
              options: MapOptions(
                initialCenter: _casablanca,
                initialZoom: 12,
                minZoom: 2,
                maxZoom: 19,
                onMapReady: _locate,
                onLongPress: (_, point) => _placeEquipment(point),
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: _package,
                  maxNativeZoom: 19,
                ),
                MarkerLayer(
                  markers: [
                    if (found != null)
                      Marker(
                        point: found,
                        width: 44,
                        height: 44,
                        alignment: Alignment.topCenter,
                        child: const Icon(Icons.place, size: 44, color: Color(0xFFC8102E)),
                      ),
                    for (final entry in equipmentRegistry.places.entries)
                      Marker(
                        point: entry.value,
                        width: 150,
                        height: 34,
                        child: _EquipmentMarker(entry.key, onTap: () => _showEquipment(entry.key, entry.value)),
                      ),
                    if (position != null)
                      Marker(
                        point: LatLng(position.latitude, position.longitude),
                        width: 24,
                        height: 24,
                        child: Container(
                          decoration: BoxDecoration(
                            color: AppPalette.mandatory,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 4),
                            boxShadow: const [BoxShadow(blurRadius: 5, color: Colors.black54)],
                          ),
                        ),
                      ),
                  ],
                ),
                Align(
                  alignment: Alignment.bottomLeft,
                  child: GestureDetector(
                    onTap: () => launchUrl(Uri.parse('https://www.openstreetmap.org/copyright')),
                    child: Container(
                      color: Colors.white70,
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      child: const Text(
                        '© Contributeurs OpenStreetMap',
                        style: TextStyle(fontSize: 11, color: Colors.black),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Positioned(
              right: 12,
              bottom: 12,
              child: Column(
                children: [
                  _MapButton(Icons.add_rounded, 'Agrandir', () => _zoom(1)),
                  const SizedBox(height: 6),
                  _MapButton(Icons.remove_rounded, 'Réduire', () => _zoom(-1)),
                  const SizedBox(height: 6),
                  _MapButton(_locating ? Icons.gps_not_fixed : Icons.my_location, 'Ma position', _locate),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  void _zoom(double change) {
    final camera = _map.camera;
    _map.move(camera.center, (camera.zoom + change).clamp(2.0, 19.0));
  }

  Widget _positionBar() {
    final c = context.colors;
    final position = _position;
    if (position == null) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Text(
            _locating ? 'Recherche de votre position…' : 'Appui long sur la carte pour placer un équipement.',
            style: TextStyle(color: c.muted),
          ),
        ),
      );
    }
    final coordinates = formatCoordinates(position.latitude, position.longitude);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Ma position GPS', style: condensed(18, weight: FontWeight.w800)),
            const SizedBox(height: 3),
            Text(
              '$coordinates (précision ${position.accuracy.round()} m)',
              style: TextStyle(fontSize: 14, color: c.muted),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: () => openChat(
                    context,
                    Assistant.safedoc,
                    draft: 'Déclare un incident à la position GPS $coordinates : ',
                  ),
                  child: const Text('Déclarer un incident ici'),
                ),
                OutlinedButton(
                  onPressed: () => _placeEquipment(LatLng(position.latitude, position.longitude)),
                  child: const Text('Placer un équipement ici'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EquipmentMarker extends StatelessWidget {
  const _EquipmentMarker(this.id, {required this.onTap});

  final String id;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(color: AppPalette.yellow, border: Border.all(color: Colors.black, width: 2)),
        child: Text(
          id,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: condensed(16, weight: FontWeight.w800, color: AppPalette.onYellow),
        ),
      ),
    );
  }
}

class _MapButton extends StatelessWidget {
  const _MapButton(this.icon, this.label, this.onPressed);

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 2,
      child: IconButton(tooltip: label, color: Colors.black, icon: Icon(icon), onPressed: onPressed),
    );
  }
}
