// Vérification du numéro : le jeton obtenu de Firebase part au serveur ; sans Firebase, aucun repli simulé.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ifret/api/backend.dart';
import 'package:ifret/api/phone_auth.dart';
import 'package:ifret/data/store.dart';
import '../support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('faux de test : le jeton porte le numéro', () async {
    final auth = FakePhoneAuth();
    await auth.sendCode('+2290197000012');
    expect(await auth.confirm('+2290197000012', '123456'), 'test-phone:+2290197000012');
    expect(auth.autoVerified.value, isFalse);
  });

  test('sans Firebase, la vérification par SMS est indisponible, jamais simulée', () async {
    PhoneAuth.firebaseReady = false;
    final auth = PhoneAuth.fromConfig();
    expect(auth, isA<UnavailablePhoneAuth>());
    await expectLater(auth.sendCode('+2290197000012'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'SMS_UNAVAILABLE')));
  });

  test('le store envoie le jeton au serveur et rend sa vérification', () async {
    final bodies = <Map<String, dynamic>>[];
    final client = MockClient((r) async {
      expect(r.url.path, '/api/v1/auth/phone/verify');
      bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
      return http.Response(
        jsonEncode({
          'data': {'phone': '+2290197000012', 'accountExists': false, 'phoneVerificationToken': 'pv-token'},
          'meta': {},
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final store = AppStore(
      api: Backend(ApiClient(baseUrl: 'http://api.test', tokenStore: MemoryTokenStore(), httpClient: client)),
      phoneAuth: FakePhoneAuth(),
    );

    await store.sendPhoneCode('0197000012');
    final verification = await store.verifyPhone('0197000012', '123456', 'REGISTER');

    expect(bodies.single, {'idToken': 'test-phone:+2290197000012', 'purpose': 'REGISTER'});
    expect(verification.token, 'pv-token');
    expect(verification.accountExists, isFalse);
  });
}
