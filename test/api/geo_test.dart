// Adresses résolues par le serveur : recherche (`geo/search`) et nom d'un lieu (`geo/reverse`).
import 'package:flutter_test/flutter_test.dart';
import 'package:ifret/api/backend.dart';
import 'package:ifret/services/device.dart';

import 'fake_server.dart';

void main() {
  test('geoSearch : lieux trouvés, profil actif envoyé', () async {
    final server = FakeServer(profile: 'SHIPPER');
    final found = await server.backend().geoSearch('dantokpa');
    expect(found.single.name, 'Marché Dantokpa');
    expect(found.single.lat, 6.3703);
    expect(server.requests.last.url.queryParameters['q'], 'dantokpa');
    expect(server.requests.last.headers['x-active-profile'], 'SHIPPER');
  });

  test('geoReverse : nom du lieu, nul sur 404', () async {
    final api = FakeServer(profile: 'CARRIER').backend();
    final place = await api.geoReverse(6.36, 2.45, profile: ApiProfile.carrier);
    expect(place!.name, 'Rue 1204');
    expect(place.detail, 'Akpakpa, Cotonou');
    expect(await api.geoReverse(6.0, 2.45), isNull);
  });

  test('describePlace et searchPlace passent par le serveur, avec repli', () async {
    final api = FakeServer(profile: 'SHIPPER').backend();

    final named = await describePlace(6.36, 2.45, api: api);
    expect((named.name, named.detail, named.lat, named.lng), ('Rue 1204', 'Akpakpa, Cotonou', 6.36, 2.45));
    // Rien trouvé (404) ou pas de serveur : les coordonnées.
    expect((await describePlace(6.0, 2.45, api: api)).detail, '6.0000, 2.4500');
    expect((await describePlace(6.36, 2.45)).name, 'Lieu choisi');

    final port = await searchPlace(' port ', api: api);
    expect((port!.name, port.lat, port.lng), ('Port autonome de Cotonou', 6.3487, 2.4313));
    expect(await searchPlace('introuvable', api: api), isNull);
    expect(await searchPlace('port'), isNull);
  });
}
