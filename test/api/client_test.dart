import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ifret/api/client.dart';

http.Response _json(int status, Object body) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

void main() {
  test('déballe data et envoie le jeton et le profil actif', () async {
    late http.Request seen;
    final client = ApiClient(
      baseUrl: 'http://api.test',
      tokenStore: MemoryTokenStore(),
      httpClient: MockClient((r) async {
        seen = r;
        return _json(200, {'data': {'ok': true}, 'meta': {}});
      }),
    );
    await client.saveTokens(const Tokens('acc', 'ref'));
    expect(await client.get('addresses', profile: ApiProfile.shipper), {'ok': true});
    expect(seen.url.toString(), 'http://api.test/api/v1/addresses');
    expect(seen.headers['authorization'], 'Bearer acc');
    expect(seen.headers['x-active-profile'], 'SHIPPER');
  });

  test('transforme { error } en ApiException', () async {
    final client = ApiClient(
      baseUrl: 'http://api.test',
      tokenStore: MemoryTokenStore(),
      httpClient: MockClient((_) async => _json(401, {'error': {'code': 'INVALID_CREDENTIALS', 'message': 'Wrong', 'details': {}}})),
    );
    await expectLater(
      client.post('auth/login', auth: false, body: {}),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'INVALID_CREDENTIALS').having((e) => e.userMessage, 'message', 'Numéro ou mot de passe incorrect.')),
    );
  });

  test('renouvelle le jeton une fois puis rejoue la requête', () async {
    final store = MemoryTokenStore();
    final calls = <String>[];
    final client = ApiClient(
      baseUrl: 'http://api.test',
      tokenStore: store,
      httpClient: MockClient((r) async {
        calls.add('${r.url.path} ${r.headers['authorization'] ?? ''}');
        if (r.url.path.endsWith('auth/refresh')) return _json(200, {'data': {'accessToken': 'new', 'refreshToken': 'ref2'}});
        return r.headers['authorization'] == 'Bearer new' ? _json(200, {'data': 1}) : _json(401, {'error': {'code': 'TOKEN_EXPIRED', 'message': ''}});
      }),
    );
    await client.saveTokens(const Tokens('old', 'ref'));
    expect(await client.get('me'), 1);
    expect(calls, ['/api/v1/me Bearer old', '/api/v1/auth/refresh ', '/api/v1/me Bearer new']);
    expect(store.tokens?.refresh, 'ref2');
  });

  test('refresh refusé : jetons effacés et session expirée signalée', () async {
    final store = MemoryTokenStore();
    var expired = false;
    final client = ApiClient(
      baseUrl: 'http://api.test',
      tokenStore: store,
      httpClient: MockClient((r) async => _json(401, {'error': {'code': r.url.path.endsWith('refresh') ? 'REFRESH_TOKEN_REUSED' : 'TOKEN_EXPIRED', 'message': ''}})),
    )..onSessionExpired = () => expired = true;
    await client.saveTokens(const Tokens('old', 'ref'));
    await expectLater(client.get('me'), throwsA(isA<ApiException>()));
    expect(expired, isTrue);
    expect(store.tokens, isNull);
    expect(client.signedIn, isFalse);
  });

  test('réseau absent : ApiException.network', () async {
    final client = ApiClient(baseUrl: 'http://api.test', tokenStore: MemoryTokenStore(), httpClient: MockClient((_) => throw http.ClientException('down')));
    await expectLater(client.get('config'), throwsA(isA<ApiException>().having((e) => e.isNetwork, 'network', isTrue)));
  });

  test('envoi de fichier : autre hôte, en-tête Host signé conservé', () async {
    late http.BaseRequest seen;
    final client = ApiClient(
      baseUrl: 'http://api.test',
      tokenStore: MemoryTokenStore(),
      httpClient: MockClient((r) async {
        seen = r;
        return http.Response('', 200);
      }),
    );
    await client.upload('http://minio:9000/bucket/key?sig=1', {'content-type': 'image/jpeg'}, [1, 2, 3], uploadHost: '10.0.2.2:9000');
    expect(seen.url.toString(), 'http://10.0.2.2:9000/bucket/key?sig=1');
    expect(seen.headers['host'], 'minio:9000');
    expect(seen.method, 'PUT');
  });

  test('trop de demandes : le délai du serveur est affiché', () {
    ApiException limited(Object? details) => ApiException(429, 'RATE_LIMITED', '', details: details);
    expect(limited(null).userMessage, 'Trop de demandes. Patiente un instant.');
    expect(limited({'retryAfterSeconds': 42}).userMessage, 'Trop de demandes. Réessaie dans 42 s.');
    expect(limited({'retryAfterSeconds': 700}).userMessage, 'Trop de demandes. Réessaie dans 12 min.');
    expect(limited({'retryAfterSeconds': 3700}).userMessage, 'Trop de demandes. Réessaie dans 2 h.');
  });
}
