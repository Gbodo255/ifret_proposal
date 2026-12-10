import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ifret/api/client.dart';
import 'package:ifret/api/http_log.dart';

void main() {
  late List<String> lines;
  String output() => lines.join('\n');

  setUp(() {
    lines = [];
    HttpLog.enabled = true;
    HttpLog.maxBody = 4000;
    HttpLog.printer = lines.add;
  });
  tearDown(() => HttpLog.enabled = false);

  ApiClient client(MockClientHandler handler, {Duration timeout = const Duration(seconds: 20)}) {
    final store = MemoryTokenStore()..tokens = const Tokens('access-token-ABCDEF', 'refresh-xyz');
    return ApiClient(baseUrl: 'http://api.test', tokenStore: store, httpClient: MockClient(handler), timeout: timeout);
  }

  test('affiche la route, les en-têtes, le corps envoyé, le statut et le corps reçu', () async {
    final api = client((r) async => http.Response(jsonEncode({'data': {'id': 'S1', 'status': 'DRAFT'}}), 201, headers: {'content-type': 'application/json'}));
    await api.restore();

    final data = await api.post('shipments', body: {'weightKg': 500}, profile: ApiProfile.shipper);

    expect(data, {'id': 'S1', 'status': 'DRAFT'}, reason: 'le corps reçu reste intact après le journal');
    final out = output();
    expect(out, contains('→ POST http://api.test/api/v1/shipments'));
    expect(out, contains('x-active-profile: SHIPPER'));
    expect(out, contains('"weightKg": 500'));
    expect(out, contains('✅ ← 201'));
    expect(out, contains('"status": "DRAFT"'));
  });

  test('envoie un x-request-id accepté par le serveur et le montre', () async {
    late http.Request seen;
    final api = client((r) async {
      seen = r;
      return http.Response('{"data":null}', 200);
    });

    await api.get('config');

    final id = seen.headers['x-request-id']!;
    expect(RegExp(r'^[A-Za-z0-9._-]{8,64}$').hasMatch(id), isTrue);
    expect(output(), contains('[x-request-id $id]'));
  });

  test('masque le jeton, le mot de passe et le jeton de rafraîchissement', () async {
    final api = client((r) async => http.Response(jsonEncode({'data': {'accessToken': 'secret-access', 'refreshToken': 'secret-refresh'}}), 200));
    await api.restore();

    await api.post('auth/login', body: {'phone': '+22997000000', 'password': 'hunter22'});

    final out = output();
    expect(out, contains('authorization: Bearer …ABCDEF'));
    expect(out, isNot(contains('access-token')));
    expect(out, isNot(contains('hunter22')));
    expect(out, isNot(contains('secret-access')));
    expect(out, isNot(contains('secret-refresh')));
    expect(out, contains('"phone": "+22997000000"'));
  });

  test('erreur du serveur : code, message, détails et requestId', () async {
    final api = client((r) async => http.Response(
        jsonEncode({
          'error': {'code': 'NO_VEHICLE_FOR_LOAD', 'message': 'Too heavy', 'details': {'maxKg': 30000}, 'requestId': 'm-abcdef-0001'}
        }),
        422));

    await expectLater(
        api.get('vehicles'), throwsA(isA<ApiException>().having((e) => e.requestId, 'requestId', 'm-abcdef-0001').having((e) => e.code, 'code', 'NO_VEHICLE_FOR_LOAD')));

    final out = output();
    expect(out, contains('⚠️ ← 422'));
    expect(out, contains('⛔ API GET /api/v1/vehicles → 422 NO_VEHICLE_FOR_LOAD  [x-request-id m-abcdef-0001]'));
    expect(out, contains('message : Too heavy'));
    expect(out, contains('"maxKg": 30000'));
  });

  test('serveur injoignable : la vraie cause est affichée et gardée', () async {
    final api = client((_) => throw http.ClientException('Connection refused'));

    await expectLater(api.get('config'), throwsA(isA<ApiException>().having((e) => e.isNetwork, 'network', isTrue).having((e) => '${e.cause}', 'cause', contains('Connection refused'))));

    expect(output(), contains('✖ GET http://api.test/api/v1/config'));
    expect(output(), contains('Connection refused'));
  });

  test('délai dépassé : affiché avec la durée', () async {
    final api = client((_) => Future.delayed(const Duration(seconds: 1), () => http.Response('{}', 200)), timeout: const Duration(milliseconds: 20));

    await expectLater(api.get('config'), throwsA(isA<ApiException>().having((e) => e.cause, 'cause', isA<Exception>())));

    expect(output(), contains('✖ GET http://api.test/api/v1/config'));
    expect(output(), contains('TimeoutException'));
  });

  test('tronque les corps trop longs', () {
    HttpLog.maxBody = 10;
    expect(HttpLog.body('a' * 25), 'aaaaaaaaaa\n… (+15 caractères, HTTP_LOG_MAX_BODY=10)');
  });

  test('résume un contenu binaire', () {
    expect(HttpLog.body(List.filled(2048, 0), contentType: 'image/jpeg'), '<binaire, 2.0 Ko, image/jpeg>');
  });

  test('coupé : rien n’est écrit et le client n’est pas enveloppé', () async {
    HttpLog.enabled = false;
    final inner = MockClient((_) async => http.Response('{}', 200));
    expect(identical(HttpLog.wrap(inner), inner), isTrue);
    HttpLog.write('ne doit pas sortir');
    expect(lines, isEmpty);
  });
}
