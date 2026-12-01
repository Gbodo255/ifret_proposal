// Vérification du numéro : le jeton obtenu (Firebase, ou simulé) part au serveur.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ifret/api/backend.dart';
import 'package:ifret/api/phone_auth.dart';
import 'package:ifret/data/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('sans Firebase, le jeton simulé porte le numéro', () async {
    final auth = FakePhoneAuth();
    await auth.sendCode('+2290197000012');
    expect(await auth.confirm('+2290197000012', '123456'), 'fake-phone:+2290197000012');
    expect(auth.autoVerified.value, isFalse);
  });

  test('Firebase n’est choisi que s’il est initialisé', () {
    PhoneAuth.firebaseReady = false;
    expect(PhoneAuth.fromConfig(), isA<FakePhoneAuth>());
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

    expect(bodies.single, {'idToken': 'fake-phone:+2290197000012', 'purpose': 'REGISTER'});
    expect(verification.token, 'pv-token');
    expect(verification.accountExists, isFalse);
  });
}
