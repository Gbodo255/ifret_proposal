import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_places_autocomplete_widgets/address_autocomplete_widgets.dart' as google;
import 'package:google_maps_places_autocomplete_widgets_native/google_maps_places_autocomplete_widgets_native.dart';

import '../data/models.dart';

abstract class PlaceAutocomplete {
  Future<List<google.Suggestion>> search(String query);
  Future<Place> resolve(google.Suggestion suggestion);
}

class PlaceAutocompleteException implements Exception {
  const PlaceAutocompleteException(this.message);
  final String message;
}

class GooglePlaceAutocomplete implements PlaceAutocomplete {
  GooglePlaceAutocomplete({
    @visibleForTesting google.PlaceApiProvider? provider,
    @visibleForTesting Future<void> Function()? initialize,
  })  : _provider = provider ?? NativePlaceApiProvider(componentCountry: 'bj', language: 'fr'),
        _initialize = initialize ?? _ensureInitialized;

  static const _androidKey = String.fromEnvironment('GOOGLE_MAPS_ANDROID_KEY');
  static const _iosKey = String.fromEnvironment('GOOGLE_MAPS_IOS_KEY');
  static String get _key => defaultTargetPlatform == TargetPlatform.iOS ? _iosKey : _androidKey;
  static Future<void>? _initialization;
  final google.PlaceApiProvider _provider;
  final Future<void> Function() _initialize;

  static Future<void> _ensureInitialized() async {
    if (_key.isEmpty) {
      throw const PlaceAutocompleteException('Clé Google Maps absente. Relance l’application avec sa configuration.');
    }
    final initialization = _initialization ??= NativePlaceApiProvider.initialize(mapsApiKey: _key);
    try {
      await initialization;
    } on PlatformException catch (error) {
      _initialization = null;
      debugPrint('Google Places initialization failed: ${error.code} | ${error.message} | ${error.details}');
      throw const PlaceAutocompleteException('La recherche d’adresses est indisponible. Réessaie dans un instant.');
    }
  }

  @override
  Future<List<google.Suggestion>> search(String query) async {
    await _initialize();
    try {
      return await _provider.fetchSuggestions(query, types: const [], includeFullSuggestionDetails: true);
    } on PlatformException catch (error) {
      debugPrint('Google Places autocomplete failed: ${error.code} | ${error.message} | ${error.details}');
      throw const PlaceAutocompleteException('La recherche d’adresses est indisponible. Réessaie dans un instant.');
    }
  }

  @override
  Future<Place> resolve(google.Suggestion suggestion) async {
    await _initialize();
    try {
      final result = await _provider.getPlaceDetailFromId(suggestion.placeId);
      final lat = result.lat, lng = result.lng;
      if (lat == null || lng == null || !lat.isFinite || !lng.isFinite || lat.abs() > 90 || lng.abs() > 180) {
        throw const PlaceAutocompleteException('Les coordonnées de cette adresse sont indisponibles.');
      }
      return Place(suggestion.mainText ?? suggestion.description, result.formattedAddress ?? suggestion.secondaryText ?? '', lat, lng);
    } on PlatformException catch (error) {
      debugPrint('Google Places details failed: ${error.code} | ${error.message} | ${error.details}');
      throw const PlaceAutocompleteException('Impossible de récupérer cette adresse. Réessaie.');
    }
  }
}
