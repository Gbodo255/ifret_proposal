// Le transporteur en mode serveur, écran par écran : disponibilité, offres en direct, étapes de la
// mission jusqu'à la livraison, positions envoyées, gains et retrait. Faux serveur + faux temps réel.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ifret/api/backend.dart' show MissionStatus;
import 'package:ifret/api/realtime.dart';
import 'package:ifret/app.dart';
import 'package:ifret/data/store.dart';
import 'package:ifret/routes.dart';
import 'package:ifret/services/device.dart' show testPosition;

import 'carrier_fake.dart';
import 'fake_server.dart';
import '../support/fakes.dart';
import '../support/places.dart';

Future<void> _wait(WidgetTester tester, [int ms = 1600]) async {
  for (var t = 0; t < ms; t += 200) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  // Un message en bas d'écran cacherait les boutons du pied.
  for (final m in tester.stateList<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))) {
    m.removeCurrentSnackBar();
  }
  await tester.pump();
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await _wait(tester);
}

Future<void> _tapText(WidgetTester tester, String text) => _tap(tester, find.text(text).last);

Future<void> _addPhoto(WidgetTester tester) => _tap(tester, find.bySemanticsLabel('Ajouter une photo').first);

Future<(AppStore, CarrierBackend, FakeRealtime)> _signIn(WidgetTester tester, {bool eligible = true, void Function(CarrierBackend)? before}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final server = FakeServer(profile: 'CARRIER', carrierStatus: 'ACTIVE');
  final carrier = CarrierBackend(server, eligible: eligible);
  before?.call(carrier);
  final rt = FakeRealtime();
  await tester.pumpWidget(IfretApp(backend: server.backend(), realtime: rt));
  tester.state<NavigatorState>(find.byType(Navigator)).pushNamedAndRemoveUntil(R.connexion, (_) => false);
  await _wait(tester, 1000);
  await tester.enterText(find.byType(TextFormField).at(0), '0197000012');
  await tester.enterText(find.byType(TextFormField).at(1), 'motdepasse');
  await _tapText(tester, 'Me connecter');
  return (tester.element(find.byType(Navigator)).store, carrier, rt);
}

void main() {
  setUpAll(() async {
    final loader = FontLoader('WorkSans');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(File('assets/fonts/WorkSans-$weight.ttf').readAsBytes().then((b) => ByteData.sublistView(b)));
    }
    await loader.load();
  });

  setUp(() => testPosition = TestPlaces.cotonou);
  tearDown(() => testPosition = null);

  testWidgets('en ligne refusé avec les motifs, puis offre reçue en direct et retirée ; positions envoyées', (tester) async {
    final (store, carrier, rt) = await _signIn(tester, eligible: false);
    expect(find.text('Tu ne peux pas encore passer en ligne'), findsOneWidget);
    expect(find.text('Un document du véhicule a expiré (assurance, visite technique…).'), findsOneWidget);
    expect(find.textContaining(formatNumber(88000)), findsNothing);
    expect(find.textContaining('Rodrigue'), findsNothing);

    await _tapText(tester, 'Hors ligne');
    expect(find.text('Voir mon dossier'), findsOneWidget);
    expect(store.online, isFalse);
    Navigator.pop(tester.element(find.text('Voir mon dossier')));
    await _wait(tester);

    carrier.eligible = true;
    await _tapText(tester, 'Hors ligne');
    expect(store.online, isTrue);
    expect(find.text('Aucune mission pour l’instant'), findsOneWidget);

    // Positions : une toutes les 4 s, par le temps réel.
    await _wait(tester, 8400);
    expect(rt.sentLocations.length, greaterThanOrEqualTo(2));
    expect(rt.sentLocations.last.lat, TestPlaces.cotonou.lat);

    rt.emit(RealtimeEvent.dispatchRequest, fakeOffer());
    await _wait(tester);
    expect(find.text('Nouvelle mission'), findsOneWidget);
    expect(find.text(money(61600)), findsOneWidget);
    expect(find.textContaining('Expire dans 0:4'), findsOneWidget);

    await _tapText(tester, 'Voir la mission');
    expect(find.text('Accepter la mission'), findsOneWidget);
    rt.emit(RealtimeEvent.dispatchWithdrawn, {'missionId': 'mi1', 'dispatchId': 'dp1', 'reason': 'TAKEN'});
    await _wait(tester);
    expect(find.text('Offre retirée'), findsOneWidget);
    expect(find.text('Un autre transporteur a pris cette mission.'), findsOneWidget);
    await _tapText(tester, 'Retour à l’accueil');
    expect(find.text('Nouvelle mission'), findsNothing);

    // Le retour à l'accueil remplace la coque : l'ancienne, fermée, ne coupe pas le suivi.
    expect(store.driving.tracking, isTrue);
    final sent = rt.sentLocations.length;
    await _wait(tester, 8400);
    expect(rt.sentLocations.length, greaterThan(sent));

    // App en arrière-plan : plus d'envoi ; au retour, le suivi reprend.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(store.driving.tracking, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(store.driving.tracking, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(store.driving.tracking, isFalse, reason: 'dernière coque fermée');
  });

  testWidgets('mission acceptée jusqu’à la livraison : trop loin, photos, QR du solde, code faux puis bon, note', (tester) async {
    final (store, carrier, rt) = await _signIn(tester);
    await _tapText(tester, 'Hors ligne');
    carrier.offers = [fakeOffer()];
    rt.emit(RealtimeEvent.dispatchRequest, fakeOffer());
    await _wait(tester);
    await _tapText(tester, 'Voir la mission');
    await _tapText(tester, 'Accepter la mission');
    expect(find.text('Vers le chargement'), findsOneWidget);
    expect(store.driving.current!.status, MissionStatus.toPickup);

    await _tapText(tester, 'Je suis arrivé au chargement');
    expect(find.textContaining('Tu es à 2 km du chargement'), findsOneWidget);
    testPosition = TestPlaces.port;
    await _tapText(tester, 'Je suis arrivé au chargement');
    expect(find.text('Photos du chargement'), findsOneWidget);

    // Sans photo : refusé sur l'appareil. Deux photos : départ.
    await _tapText(tester, 'Chargement terminé, je pars');
    expect(find.text('Prends au moins 2 photos avant de partir.'), findsOneWidget);
    await _addPhoto(tester);
    await _addPhoto(tester);
    await _tapText(tester, 'Chargement terminé, je pars');
    expect(carrier.photos['PICKUP'], 2);
    expect(find.text('En route vers la livraison'), findsOneWidget);

    await _tapText(tester, 'Je suis arrivé à destination');
    expect(find.text('Tu es arrivé.\nNe décharge pas encore.'), findsOneWidget);
    expect(find.textContaining(money(35000)), findsOneWidget);
    await _tapText(tester, 'Montrer le QR du solde');
    expect(find.text('7K4P2Q'), findsOneWidget);

    carrier.status = 'BALANCE_PAID';
    rt.emit(RealtimeEvent.missionStatus, {'missionId': 'mi1', 'reference': 'MI-261201-4F7K', 'from': 'AT_DESTINATION', 'to': 'BALANCE_PAID', 'actorType': 'SYSTEM'});
    await _wait(tester);
    expect(find.text('Paiement confirmé'), findsOneWidget);
    await _tapText(tester, 'Passer à la livraison');

    await _addPhoto(tester);
    await tester.enterText(find.byType(TextField), '1111');
    await tester.pump();
    await _tapText(tester, 'Valider la livraison');
    expect(find.text('Code incorrect. Il te reste 2 essais.'), findsOneWidget);
    expect(carrier.photos['DELIVERY'], 1);

    await tester.enterText(find.byType(TextField), '4821');
    await tester.pump();
    await _tapText(tester, 'Valider la livraison');
    expect(find.text('Livraison validée'), findsOneWidget);
    expect(find.text('+ ${formatNumber(61600)}'), findsOneWidget);

    await _tapText(tester, 'Paiement rapide');
    await _tapText(tester, 'Envoyer ma note');
    expect(carrier.rating!['score'], 5);
    expect(carrier.rating!['reasons'], ['QUICK_PAYMENT']);
    expect(find.text('Mes gains'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reprise de la mission au lancement ; code faux trois fois : livraison bloquée', (tester) async {
    await _signIn(tester, before: (carrier) {
      carrier
        ..status = 'BALANCE_PAID'
        ..photos['DELIVERY'] = 1;
    });
    // La mission en cours s'ouvre d'elle-même, à son étape.
    expect(find.text('Le code de livraison'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tester.enterText(find.byType(TextField), '0000');
      await tester.pump();
      await _tapText(tester, 'Valider la livraison');
    }
    expect(find.textContaining('la livraison est bloquée'), findsOneWidget);
    expect(find.text('Appeler l’assistance ILT'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('gains par jour, retrait demandé puis listé', (tester) async {
    final (_, carrier, _) = await _signIn(tester);
    await _tapText(tester, 'Gains');
    expect(find.text('Mes gains'), findsOneWidget);
    expect(find.text('Solde retirable'), findsOneWidget);
    expect(find.textContaining(formatNumber(96000)), findsNothing);

    await _tapText(tester, 'Retirer');
    await tester.enterText(find.byType(TextFormField).first, '500');
    await tester.pump();
    await _tapText(tester, 'Demander le retrait');
    expect(find.text('Le minimum est de ${money(1000)}.'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).first, '50000');
    await tester.pump();
    await _tapText(tester, 'Demander le retrait');
    expect(carrier.payouts.single['amount'], 50000);
    expect(find.text('Retrait PO-261201-0001'), findsOneWidget);

    await _tapText(tester, 'Relevé');
    expect(find.text('Mission livrée'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
