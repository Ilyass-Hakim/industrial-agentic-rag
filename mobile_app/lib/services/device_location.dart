import 'dart:async';

import 'package:geolocator/geolocator.dart';

/// Why the position could not be read, in words shown to the user.
class LocationException implements Exception {
  const LocationException(this.message);

  final String message;
}

/// The GPS position of the device, after asking for the permission.
Future<Position> currentPosition() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const LocationException("La localisation est désactivée. Activez-la dans les réglages de l'appareil.");
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      throw const LocationException("L'accès à la position est refusé. Autorisez-le dans les réglages.");
    }
    return await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)),
    );
  } on LocationException {
    rethrow;
  } on TimeoutException {
    throw const LocationException('Position introuvable. Rapprochez-vous d\'une fenêtre, puis réessayez.');
  } catch (_) {
    throw const LocationException('La position est indisponible sur cet appareil.');
  }
}

/// "33.57310, -7.58984"
String formatCoordinates(double latitude, double longitude) =>
    '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';
