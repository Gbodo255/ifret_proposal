// Faux serveur partagé par les tests : répond comme ifret_backend_v2, sans réseau.
//
// Chaque domaine enregistre ses routes : `server.on('GET', r'missions/[^/]+', (r, m) => server.ok({...}))`.
// La dernière route enregistrée gagne : un test peut ainsi remplacer une réponse par défaut.
import 'dart:convert';
import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ifret/api/backend.dart';

typedef FakeHandler = FutureOr<Object?> Function(http.Request request, RegExpMatch match);

Map<String, Object?> fakeMe({required String profile, String? carrierStatus, String id = 'u1'}) => {
      'id': id,
      'phone': '+2290197000012',
      'firstName': 'Awa',
      'lastName': 'Zinsou',
      'email': null,
      'companyName': null,
      'profiles': [profile],
      'carrier': carrierStatus == null ? null : {'id': 'c1', 'status': carrierStatus, 'teamCode': null},
      'driver': null,
    };

/// Lieux connus du faux serveur pour `geo/search`.
const fakeGeoPlaces = [
  {'name': 'Marché Dantokpa', 'detail': 'Cotonou, Littoral', 'lat': 6.3703, 'lng': 2.4339},
  {'name': 'Port autonome de Cotonou', 'detail': 'Cotonou, Littoral', 'lat': 6.3487, 'lng': 2.4313},
  {'name': 'Marché Arzèkè', 'detail': 'Parakou, Borgou', 'lat': 9.3400, 'lng': 2.6300},
];

/// Réponse d'erreur au format du serveur, à rendre depuis un [FakeHandler].
class FakeError {
  const FakeError(this.status, this.code, {this.details});
  final int status;
  final String code;
  final Object? details;
}

/// Réponse avec `meta` (pagination, curseur, non-lus), à rendre depuis un [FakeHandler].
class FakePage {
  const FakePage(this.data, this.meta);
  final Object? data;
  final Map<String, Object?> meta;
}

class FakeServer {
  /// Avec [profile] (SHIPPER ou CARRIER), les routes du compte (lots 0 à 3) sont prêtes.
  FakeServer({this.profile, this.carrierStatus}) {
    if (profile != null) _accountRoutes();
  }

  final String? profile;
  final String? carrierStatus;

  /// Requêtes reçues : « POST missions ».
  final calls = <String>[];

  /// Requêtes reçues, complètes (en-têtes, corps).
  final requests = <http.Request>[];

  final _routes = <(String method, RegExp path, FakeHandler handler)>[];

  /// Enregistre une route. [path] : expression régulière sur le chemin sans `/api/v1/`, ancrée.
  void on(String method, String path, FakeHandler handler) => _routes.insert(0, (method, RegExp('^$path\$'), handler));

  /// Corps JSON de la dernière requête [method] [path] (chemin exact).
  Map<String, dynamic>? lastBody(String method, String path) {
    final r = requests.lastWhere((r) => r.method == method && _path(r) == path, orElse: () => http.Request('GET', Uri()));
    return r.body.isEmpty ? null : jsonDecode(r.body) as Map<String, dynamic>;
  }

  Backend backend({TokenStore? tokens}) => Backend(ApiClient(baseUrl: 'http://api.test', tokenStore: tokens ?? MemoryTokenStore(), httpClient: MockClient(handle)));

  static String _path(http.Request r) => r.url.path.replaceFirst('/api/v1/', '');

  Future<http.Response> handle(http.Request r) async {
    final path = _path(r);
    calls.add('${r.method} $path');
    requests.add(r);
    for (final (method, pattern, handler) in _routes) {
      if (method != r.method) continue;
      final match = pattern.firstMatch(path);
      if (match == null) continue;
      final result = await handler(r, match);
      return switch (result) {
        FakeError(:final status, :final code, :final details) => _json({'error': {'code': code, 'message': code, 'details': details}}, status),
        FakePage(:final data, :final meta) => _json({'data': data, 'meta': meta}, 200),
        http.Response() => result,
        _ => _json({'data': result, 'meta': {}}, 200),
      };
    }
    return _json({'error': {'code': 'NOT_FOUND', 'message': path}}, 404);
  }

  static http.Response _json(Object body, int status) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

  void _accountRoutes() {
    on('POST', 'auth/login', (r, _) => (jsonDecode(r.body) as Map)['password'] == 'motdepasse'
        ? {'accessToken': 'a', 'refreshToken': 'r', 'user': fakeMe(profile: profile!, carrierStatus: carrierStatus)}
        : const FakeError(401, 'INVALID_CREDENTIALS'));
    on('POST', 'auth/logout', (r, m) => null);
    on('GET', 'me', (r, m) => fakeMe(profile: profile!, carrierStatus: carrierStatus));
    on('GET', 'catalog/vehicle-categories', (r, m) => [
          {'id': 'vc-truck', 'code': 'TRUCK_10T', 'maxPayloadKg': 10000, 'requiresAnatt': true},
          {'id': 'vc-van', 'code': 'VAN', 'maxPayloadKg': 1500, 'requiresAnatt': false},
        ]);
    on('GET', 'config', (r, m) => {
          'depositRate': 0.5,
          'quoteTtlMinutes': 30,
          'maxScheduleDays': 30,
          'enabledOperators': ['MTN', 'MOOV', 'CELTIIS'],
          'paymentFeeRate': 0.015,
          'verificationTargetHours': 48,
          'supportPhone': '+2290121000000',
        });
    on('GET', 'catalog/goods-categories', (r, m) => [
          {'id': 'g-mat', 'code': 'MATERIALS', 'status': 'ALLOWED'},
        ]);
    on('GET', 'me/notifications', (r, m) => FakePage([
          {'id': 'n1', 'event': 'WELCOME', 'title': 'Bienvenue sur i-fret', 'body': 'Ton compte est prêt.', 'missionId': null, 'readAt': null, 'createdAt': DateTime.now().toUtc().toIso8601String()},
        ], const {'page': 1, 'perPage': 20, 'total': 1, 'totalPages': 1, 'unread': 1}));
    on('POST', 'me/notifications/read', (r, m) => {'updated': 1});
    on('GET', 'me/mobile-money-accounts', (r, m) => [
          {'id': 'm1', 'purpose': r.url.queryParameters['purpose'], 'operator': 'MOOV', 'phone': '+2290197000012', 'holderName': null, 'isDefault': true},
        ]);
    on('GET', 'addresses', (r, m) => [
          {'id': 'a1', 'label': 'Entrepôt Akpakpa', 'kind': 'PICKUP', 'address': 'Rue 1204, Cotonou', 'location': {'lat': 6.36, 'lng': 2.45}, 'contactName': null, 'isDefault': true},
        ]);
    // Adresses : quelques lieux fixes de Cotonou ; « introuvable » ne donne rien, la mer (lat < 6.3) non plus.
    on('GET', 'geo/search', (r, m) {
      final q = (r.url.queryParameters['q'] ?? '').toLowerCase();
      return [for (final p in fakeGeoPlaces) if (q.isNotEmpty && '${p['name']} ${p['detail']}'.toLowerCase().contains(q)) p].take(5).toList();
    });
    on('GET', 'geo/reverse', (r, m) {
      final lat = double.parse(r.url.queryParameters['lat']!), lng = double.parse(r.url.queryParameters['lng']!);
      if (lat < 6.3) return const FakeError(404, 'NOT_FOUND');
      return {'name': 'Rue 1204', 'detail': 'Akpakpa, Cotonou', 'lat': lat, 'lng': lng};
    });
    on('GET', 'carrier/profile', (r, m) => {'status': carrierStatus, 'teamCode': null, 'payoutAccount': null, 'verificationTargetHours': 48, 'latestVerification': null});
    on('GET', 'carrier/vehicles', (r, m) => [
          {'id': 'v1', 'category': {'code': 'VAN'}, 'plateNumber': 'AB1234RB', 'payloadKg': 1500, 'status': 'DRAFT'},
        ]);
    on('GET', 'carrier/documents', (r, m) => [
          {'id': 'd1', 'type': 'ID_CARD', 'status': 'PENDING', 'expiresAt': null, 'rejectionReason': null},
          {'id': 'd2', 'type': 'SELFIE', 'status': 'REJECTED', 'expiresAt': null, 'rejectionReason': 'BLURRY_PHOTO'},
        ]);
    on('GET', r'carrier/vehicles/[^/]+/documents', (r, m) => []);
    if (profile == 'SHIPPER') on('GET', 'missions', (r, m) => const FakePage([], {'page': 1, 'perPage': 20, 'total': 0, 'totalPages': 1}));
  }
}
