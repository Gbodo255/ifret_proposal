import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_places_autocomplete_widgets/address_autocomplete_widgets.dart' as google;
import 'package:ifret/services/place_autocomplete.dart';

class _Provider extends google.PlaceApiProvider {
  String? query;
  String? selectedId;
  google.Place details = google.Place(lat: 6.37, lng: 2.43, formattedAddress: 'Cotonou, Bénin');
  bool fail = false;

  @override
  Future<List<google.Suggestion>> fetchSuggestions(String input, {bool includeFullSuggestionDetails = false, required List<google.AutoCompleteType> types}) async {
    if (fail) throw PlatformException(code: 'API_ERROR');
    query = input;
    expect(includeFullSuggestionDetails, isTrue);
    expect(types, isEmpty);
    return [google.Suggestion('place-1', 'Marché Dantokpa, Cotonou', mainText: 'Marché Dantokpa', secondaryText: 'Cotonou')];
  }

  @override
  Future<google.Place> getPlaceDetailFromId(String placeId) async {
    if (fail) throw PlatformException(code: 'API_ERROR');
    selectedId = placeId;
    return details;
  }
}

void main() {
  test('les prédictions et les coordonnées du lieu choisi viennent du fournisseur', () async {
    final provider = _Provider();
    final autocomplete = GooglePlaceAutocomplete(provider: provider, initialize: () async {});
    final suggestions = await autocomplete.search('marché');
    final place = await autocomplete.resolve(suggestions.single);
    expect(provider.query, 'marché');
    expect(provider.selectedId, 'place-1');
    expect(place.name, 'Marché Dantokpa');
    expect(place.detail, 'Cotonou, Bénin');
    expect((place.lat, place.lng), (6.37, 2.43));
  });

  test('un lieu sans coordonnées valides est refusé', () async {
    final provider = _Provider()..details = google.Place(lat: null, lng: 2.43);
    final autocomplete = GooglePlaceAutocomplete(provider: provider, initialize: () async {});
    await expectLater(
      autocomplete.resolve(google.Suggestion('place-1', 'Marché')),
      throwsA(isA<PlaceAutocompleteException>()),
    );
  });

  test('les erreurs du SDK sont signalées à l’interface', () async {
    final provider = _Provider()..fail = true;
    final autocomplete = GooglePlaceAutocomplete(provider: provider, initialize: () async {});
    await expectLater(autocomplete.search('marché'), throwsA(isA<PlaceAutocompleteException>()));
    await expectLater(autocomplete.resolve(google.Suggestion('place-1', 'Marché')), throwsA(isA<PlaceAutocompleteException>()));
  });
}
