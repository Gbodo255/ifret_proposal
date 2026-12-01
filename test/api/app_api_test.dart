// L'app en mode serveur, face à un faux serveur qui répond comme ifret_backend_v2.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ifret/app.dart';
import 'package:ifret/data/store.dart';
import 'package:ifret/routes.dart';

import 'fake_server.dart';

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

Future<AppStore> _openLogin(WidgetTester tester, FakeServer server) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(IfretApp(backend: server.backend()));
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
    final server = FakeServer(profile: 'SHIPPER');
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
    final server = FakeServer(profile: 'CARRIER', carrierStatus: 'DRAFT');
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
