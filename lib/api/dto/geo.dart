import 'common.dart';

// Adresses : recherche et nom d'un lieu, résolus par le serveur (Google Geocoding côté serveur).

/// Lieu trouvé : nom court (« Marché Dantokpa »), précision (« Cotonou, Littoral ») et coordonnées.
class GeoPlaceDto {
  const GeoPlaceDto(this.name, this.detail, this.lat, this.lng);
  final String name;
  final String detail;
  final double lat;
  final double lng;

  factory GeoPlaceDto.fromJson(Json j) => GeoPlaceDto(
        (j['name'] as String?) ?? '',
        (j['detail'] as String?) ?? '',
        (j['lat'] as num).toDouble(),
        (j['lng'] as num).toDouble(),
      );
}
