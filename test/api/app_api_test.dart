// L'app en mode serveur, face à un faux serveur qui répond comme ifret_backend_v2.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ifret/api/backend.dart';
import 'package:ifret/app.dart';
import 'package:ifret/data/store.dart';
import 'package:ifret/routes.dart';

Map<String, Object?> _me({required String profile, String? carrierStatus}) => {
      'id': 'u1',
      'phone': '+2290197000012',
      'firstName': 'Awa',
      'lastName': 'Zinsou',
      'email': null,
      'companyName': null,
      'profiles': [profile],
      'carrier': carrierStatus == null ? null : {'id': 'c1', 'status': carrierStatus, 'teamCode': null},
      'driver': null,
    };

/// Faux serveur : chaque requête est notée dans [calls].
class _FakeServer {
  _FakeServer({required this.profile, this.carrierStatus});
  final String profile;
  final String? carrierStatus;
  final calls = <String>[];

  http.Response _ok(Object? data, [int status = 200]) => http.Response(jsonEncode({'data': data, 'meta': {}}), status, headers: {'content-type': 'application/json'});

  Future<http.Response> handle(http.Request r) async {
    final path = r.url.path.replaceFirst('/api/v1/', '');
    calls.add('${r.method} $path');
    return switch ((r.method, path)) {
      ('POST', 'auth/login') => (jsonDecode(r.body) as Map)['password'] == 'motdepasse'
          ? _ok({'accessToken': 'a', 'refreshToken': 'r', 'user': _me(profile: profile, carrierStatus: carrierStatus)})
          : http.Response(jsonEncode({'error': {'code': 'INVALID_CREDENTIALS', 'message': ''}}), 401),
      ('GET', 'catalog/vehicle-categories') => _ok([
          {'id': 'vc-truck', 'code': 'TRUCK_10T', 'maxPayloadKg': 10000, 'requiresAnatt': true},
          {'id': 'vc-van', 'code': 'VAN', 'maxPayloadKg': 1500, 'requiresAnatt': false},
        ]),
      ('GET', 'catalog/goods-categories') => _ok([
          {'id': 'g-mat', 'code': 'MATERIALS', 'status': 'ALLOWED'},
        ]),
      ('GET', 'me/notifications') => _ok([
          {'id': 'n1', 'event': 'WELCOME', 'title': 'Bienvenue sur i-fret', 'body': 'Ton compte est prêt.', 'missionId': null, 'readAt': null, 'createdAt': DateTime.now().toUtc().toIso8601String()},
        ]),
      ('GET', 'me/mobile-money-accounts') => _ok([
          {'id': 'm1', 'purpose': r.url.queryParameters['purpose'], 'operator': 'MOOV', 'phone': '+2290197000012', 'holderName': null, 'isDefault': true},
        ]),
      ('GET', 'addresses') => _ok([
          {'id': 'a1', 'label': 'Entrepôt Akpakpa', 'kind': 'PICKUP', 'address': 'Rue 1204, Cotonou', 'location': {'lat': 6.36, 'lng': 2.45}, 'contactName': null, 'isDefault': true},
        ]),
      ('GET', 'carrier/profile') => _ok({'status': carrierStatus, 'teamCode': null, 'payoutAccount': null, 'verificationTargetHours': 48, 'latestVerification': null}),
      ('GET', 'carrier/vehicles') => _ok([
          {'id': 'v1', 'category': {'code': 'VAN'}, 'plateNumber': 'AB1234RB', 'payloadKg': 1500, 'status': 'DRAFT'},
        ]),
      ('GET', 'carrier/documents') => _ok([
          {'id': 'd1', 'type': 'ID_CARD', 'status': 'PENDING', 'expiresAt': null, 'rejectionReason': null},
          {'id': 'd2', 'type': 'SELFIE', 'status': 'REJECTED', 'expiresAt': null, 'rejectionReason': 'BLURRY_PHOTO'},
        ]),
      ('GET', 'carrier/vehicles/v1/documents') => _ok([]),
      ('POST', 'me/notifications/read') => _ok({'updated': 1}),
      _ => http.Response(jsonEncode({'error': {'code': 'NOT_FOUND', 'message': path}}), 404),
    };
  }
}

Future<void> _wait(WidgetTester tester, [int ms = 1600]) async {
  for (var t = 0; t < ms; t += 200) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await _wait(tester);
}

Future<AppStore> _openLogin(WidgetTester tester, _FakeServer server) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = Backend(ApiClient(baseUrl: 'http://api.test', tokenStore: MemoryTokenStore(), httpClient: MockClient(server.handle)));
  await tester.pumpWidget(IfretApp(backend: backend));
  tester.state<NavigatorState>(find.byType(Navigator)).pushNamedAndRemoveUntil(R.connexion, (_) => false);
  await _wait(tester, 1000);
  return tester.element(find.byType(Navigator)).store;
}

Future<void> _login(WidgetTester tester, String password) async {
  await tester.enterText(find.byType(TextFormField).at(0), '0197000012');
  await tester.enterText(find.byType(TextFormField).at(1), password);
  await _tap(tester, 'Me connecter');
}

void main() {
  setUpAll(() async {
    final loader = FontLoader('WorkSans');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(File('assets/fonts/WorkSans-$weight.ttf').readAsBytes().then((b) => ByteData.sublistView(b)));
    }
    await loader.load();
  });

  testWidgets('chargeur : mauvais mot de passe signalé, puis compte chargé depuis le serveur', (tester) async {
    final server = _FakeServer(profile: 'SHIPPER');
    final store = await _openLogin(tester, server);
    expect(store.live, isTrue);
    expect(store.addresses, isEmpty, reason: 'aucune donnée de démonstration ne doit apparaître comme à soi');

    await _login(tester, 'faux-mot');
    expect(find.text('Numéro ou mot de passe incorrect.'), findsOneWidget);

    await _login(tester, 'motdepasse');
    expect(find.text('Bonjour, Awa'), findsOneWidget);
    expect(store.chargeur.name, 'Awa Zinsou');
    expect(store.chargeur.phone, '0197000012');
    expect(store.addresses.single.id, 'a1');
    expect(store.accountOf(Role.chargeur).operator, 'moov');
    expect(store.unreadNotifs(Role.chargeur), 1);
    expect(server.calls, contains('GET me/mobile-money-accounts'));

    await store.markRead(Role.chargeur);
    expect(server.calls.last, 'POST me/notifications/read');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('transporteur au dossier en brouillon : reprend sur ses documents, pièce refusée signalée', (tester) async {
    final server = _FakeServer(profile: 'CARRIER', carrierStatus: 'DRAFT');
    final store = await _openLogin(tester, server);
    await _login(tester, 'motdepasse');

    expect(find.text('Tes documents'), findsOneWidget);
    expect(store.vehicle, Vehicle.van);
    expect(store.plate, 'AB1234RB');
    expect(store.documents, {'ID_CARD'});
    // Camionnette : pas d'autorisation ANaTT.
    expect(store.requiredDocuments, isNot(contains('ANATT_AUTHORIZATION')));
    expect(find.text('Refusée par ILT : photo floue'), findsOneWidget);
    expect(find.text('Compte de versement'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
