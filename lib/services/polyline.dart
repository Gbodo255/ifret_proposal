import '../data/models.dart';

/// Décode un tracé encodé (format polyline de Google, précision 5) en points de la carte.
/// Un tracé mal formé donne une liste vide : la carte retombe sur un trait droit.
List<Place> decodePolyline(String? encoded) {
  if (encoded == null || encoded.isEmpty) return const [];
  final points = <Place>[];
  var index = 0, lat = 0, lng = 0;
  int? next() {
    var result = 0, shift = 0;
    while (true) {
      if (index >= encoded.length || shift > 30) return null;
      final b = encoded.codeUnitAt(index++) - 63;
      if (b < 0 || b > 63) return null;
      result |= (b & 0x1f) << shift;
      shift += 5;
      if (b < 0x20) break;
    }
    return (result & 1) != 0 ? ~(result >> 1) : result >> 1;
  }

  while (index < encoded.length) {
    final dLat = next(), dLng = next();
    if (dLat == null || dLng == null) return const [];
    lat += dLat;
    lng += dLng;
    points.add(Place('', '', lat / 1e5, lng / 1e5));
  }
  return points;
}
