import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../api/dto.dart' show LatLng, LocationPoint;
import 'device.dart';

// Position du camion envoyée au serveur pendant la conduite, au premier plan seulement (V1).

StreamSubscription<Position>? _feed;
Position? _last;

/// Dernière position connue de l'appareil, pour `driver:location`. Nulle sans autorisation ni signal.
Future<LocationPoint?> devicePosition() async {
  if (inTest) {
    final p = testPositionForDevice;
    return p == null ? null : LocationPoint(p.lat, p.lng, DateTime.now());
  }
  try {
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return null;
    _feed ??= Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 5)).listen((p) => _last = p, onError: (Object _) {});
    final p = _last ?? (kIsWeb ? null : await Geolocator.getLastKnownPosition());
    if (p == null) return null;
    return LocationPoint(p.latitude, p.longitude, p.timestamp.toUtc(), speed: p.speed >= 0 ? p.speed : null, heading: p.heading >= 0 ? p.heading : null, accuracy: p.accuracy);
  } catch (_) {
    return null;
  }
}

/// Coupe le suivi GPS (app en arrière-plan, déconnexion).
void stopPositionFeed() {
  _feed?.cancel();
  _feed = null;
  _last = null;
}

/// Position précise du moment, pour « Je suis arrivé ». Nulle si le GPS ne répond pas.
Future<LatLng?> currentLatLng() async {
  if (inTest) {
    final p = testPositionForDevice;
    return p == null ? null : LatLng(p.lat, p.lng);
  }
  try {
    final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)));
    return LatLng(p.latitude, p.longitude);
  } catch (_) {
    final fallback = await devicePosition();
    return fallback == null ? null : LatLng(fallback.lat, fallback.lng);
  }
}
