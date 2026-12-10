// Parcours du chargeur en mode serveur, face au faux serveur et au faux temps réel :
// commande, paiement, recherche, suivi, ajustements, solde, annulation, fin de course.
import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ifret/api/backend.dart' show ApiException, MissionStatus;
import 'package:ifret/api/realtime.dart';
import 'package:ifret/app.dart';
import 'package:ifret/data/store.dart';
import 'package:ifret/routes.dart';
import 'package:ifret/services/kkiapay.dart' show kkiapayTestTransaction;
import 'package:ifret/services/polyline.dart';
import 'package:ifret/widgets/ui.dart' show Dig;
import 'package:ifret/widgets/map.dart' show IfMap;
import 'package:ifret/widgets/ui.dart' show Cta;

import 'fake_server.dart';
import '../support/fakes.dart';
import '../support/places.dart';

final _now = DateTime.now().toUtc().toIso8601String();

Map<String, Object?> _place(String address, double lat, double lng) => {'address': address, 'details': null, 'location': {'lat': lat, 'lng': lng}};

const _driver = {'id': 'd1', 'firstName': 'Rodrigue', 'lastName': 'Hounkpè', 'phone': '+2290196442018', 'photoUrl': null, 'ratingAvg': 4.8, 'ratingCount': 12};

Map<String, Object?> _adjustment(String id, {String status = 'PENDING_SHIPPER', int amount = 8000, String type = 'OVERWEIGHT'}) =>
    {'id': id, 'missionId': 'mi1', 'type': type, 'amount': amount, 'note': '600 kg en plus', 'status': status, 'shipperRefusalNote': null, 'arbitrationNote': null, 'decidedAt': null, 'photos': [], 'createdAt': _now};

Map<String, Object?> _mission({
  String status = 'PENDING_DEPOSIT',
  String? deliveryCode,
  List<Map<String, Object?>> adjustments = const [],
  int adjustmentsAmount = 0,
  int? balanceAmount,
  int outstandingAmount = 0,
  Map<String, Object?> timeline = const {},
}) =>
    {
      'id': 'mi1',
      'reference': 'MI-261201-4F7K',
      'status': status,
      'scheduledAt': null,
      'pickup': {..._place('Port autonome de Cotonou', 6.3486, 2.4313), 'contactName': null, 'contactPhone': null},
      'dropoff': _place('Marché Arzèkè, Parakou', 9.33, 2.6283),
      'recipient': {'name': 'Aïcha Bio', 'phone': '+2290196000034'},
      'goods': {'categoryId': 'g-mat', 'description': null, 'loadMeasure': 'WEIGHT', 'weightKg': 8000, 'volumeM3': null, 'packagesCount': 120, 'isFragile': false, 'isPerishable': false, 'isRefrigerated': false},
      'options': {'loading': true, 'unloading': true, 'floorsCount': 0, 'isUrgent': false},
      'vehicleCategory': {'id': 'vc-truck', 'code': 'TRUCK_10T', 'nameKey': 'vehicle.truck'},
      'distanceM': 415000,
      'durationS': 21600,
      'routePolyline': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
      'amounts': {
        'price': 100000,
        'priceMin': 90000,
        'priceMax': 110000,
        'discountAmount': 0,
        'adjustmentsAmount': adjustmentsAmount,
        'totalAmount': 100000 + adjustmentsAmount,
        'depositRate': 0.5,
        'depositAmount': 50000,
        'depositStatus': status == 'PENDING_DEPOSIT' ? 'PENDING' : 'SUCCEEDED',
        'balanceAmount': balanceAmount,
        'outstandingAmount': outstandingAmount,
      },
      'deliveryCode': deliveryCode,
      'driver': const ['PENDING_DEPOSIT', 'SEARCHING', 'AWAITING_DECISION'].contains(status) ? null : _driver,
      'vehicle': const ['PENDING_DEPOSIT', 'SEARCHING', 'AWAITING_DECISION'].contains(status) ? null : {'id': 'v1', 'plateNumber': 'AB 4521 RB', 'category': null},
      'photos': [],
      'adjustments': adjustments,
      'timeline': timeline,
      'cancellation': null,
      'createdAt': _now,
    };

Map<String, Object?> _summary(Map<String, Object?> m) {
  final amounts = m['amounts']! as Map;
  return {
    'id': m['id'],
    'reference': m['reference'],
    'status': m['status'],
    'scheduledAt': null,
    'pickupAddress': (m['pickup']! as Map)['address'],
    'dropoffAddress': (m['dropoff']! as Map)['address'],
    'vehicleCategory': m['vehicleCategory'],
    'totalAmount': amounts['totalAmount'],
    'depositAmount': amounts['depositAmount'],
    'outstandingAmount': amounts['outstandingAmount'],
    'createdAt': m['createdAt'],
  };
}

/// Paiement tel que le serveur le rend. Par défaut FedaPay : demande envoyée au téléphone, pas de
/// widget, frais de 1,5 % ajoutés. [widget] : secours KKiaPay, sans frais ajoutés par le serveur.
Map<String, Object?> _payment({
  String id = 'p1',
  String purpose = 'DEPOSIT',
  int amount = 50000,
  String status = 'PROCESSING',
  bool widget = false,
  int? fee,
  String operator = 'MOOV',
  String phone = '+2290197000012',
}) {
  final customerFee = fee ?? (widget ? 0 : (amount * 15 / 1000).ceil());
  return {
      'id': id,
      'reference': 'PAY-1',
      'missionId': 'mi1',
      'purpose': purpose,
      'amount': amount,
      'customerFee': customerFee,
      'chargedAmount': amount + customerFee,
      'gatewayFee': null,
      'gateway': widget ? 'KKIAPAY' : 'FEDAPAY',
      'operator': operator,
      'phone': phone,
      'channel': 'IN_APP',
      'status': status,
      'failureReason': null,
      'expiresAt': null,
      'confirmedAt': null,
      'widget': widget ? {'publicKey': 'pk', 'sandbox': true, 'amount': amount, 'reference': 'PAY-1', 'phone': phone} : null,
    };
}

/// Le serveur reprend l'opérateur et le numéro envoyés par l'app.
Map<String, Object?> _echoPayment(http.Request r, {String id = 'p1', String purpose = 'DEPOSIT', int amount = 50000, int? fee}) {
  final body = jsonDecode(r.body) as Map<String, dynamic>;
  return _payment(id: id, purpose: purpose, amount: amount, fee: fee, operator: body['operator'] as String, phone: body['phone'] as String);
}

Map<String, dynamic> _body(FakeServer server, String method, String path) => server.lastBody(method, path) ?? const {};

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

/// Attend une action du magasin en laissant tourner l'app.
Future<T> _run<T>(WidgetTester tester, Future<T> future) async {
  await _wait(tester, 600);
  return future;
}

/// Ouvre l'app, connecte le chargeur, puis ouvre [route].
Future<(AppStore, FakeRealtime, NavigatorState)> _open(WidgetTester tester, FakeServer server, {String route = R.c, Object? args}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final rt = FakeRealtime();
  await tester.pumpWidget(IfretApp(backend: server.backend(), realtime: rt));
  final navigator = tester.state<NavigatorState>(find.byType(Navigator));
  final store = tester.element(find.byType(Navigator)).store;
  await _run(tester, store.login('0197000012', 'motdepasse'));
  navigator.pushNamedAndRemoveUntil(R.c, (_) => false);
  await _wait(tester, 800);
  if (route != R.c) {
    navigator.pushNamed(route, arguments: args);
    await _wait(tester);
  }
  return (store, rt, navigator);
}

/// Faux serveur du chargeur : [mission] est la course telle que le serveur la rend à cet instant.
FakeServer _server(Map<String, Object?> Function() mission, {bool listed = true}) => FakeServer(profile: 'SHIPPER')
  ..on('GET', 'missions', (r, m) => FakePage(listed ? [_summary(mission())] : [], {'page': 1, 'perPage': 20, 'total': listed ? 1 : 0, 'totalPages': 1}))
  ..on('GET', 'missions/mi1', (r, m) => mission());

void main() {
  setUpAll(() async {
    final loader = FontLoader('WorkSans');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(File('assets/fonts/WorkSans-$weight.ttf').readAsBytes().then((b) => ByteData.sublistView(b)));
    }
    await loader.load();
  });

  test('le tracé du serveur se décode en points', () {
    final points = decodePolyline('_p~iF~ps|U_ulLnnqC_mqNvxq`@');
    expect([for (final p in points) (p.lat, p.lng)], [(38.5, -120.2), (40.7, -120.95), (43.252, -126.453)]);
    expect(decodePolyline('_p~iF'), isEmpty);
    expect(decodePolyline(null), isEmpty);
  });

  testWidgets('le trajet affiche le tracé, la distance et la durée du serveur', (tester) async {
    final server = _server(() => _mission(), listed: false)
      ..on('POST', 'maps/route', (r, m) => {
            'distanceM': 14120,
            'durationS': 1680,
            'polyline': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
          });
    final (store, _, navigator) = await _open(tester, server);
    store.update(() => store.draft
      ..pickup = TestPlaces.port
      ..dropoff = TestPlaces.arzeke);
    navigator.pushNamed(R.cTrajet);
    await _wait(tester);

    expect(_body(server, 'POST', 'maps/route'), {
      'origin': {'lat': TestPlaces.port.lat, 'lng': TestPlaces.port.lng},
      'destination': {'lat': TestPlaces.arzeke.lat, 'lng': TestPlaces.arzeke.lng},
    });
    expect(find.text('14,1 km · 28 min'), findsOneWidget);
    final map = tester.widget<IfMap>(find.byType(IfMap));
    expect(map.route, hasLength(3));
    expect(map.showFallbackLine, isFalse);
    expect(tester.widget<Cta>(find.byWidgetPredicate((w) => w is Cta && w.text == 'Continuer')).onTap, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('un trajet indisponible ou invalide bloque la suite et peut être relancé', (tester) async {
    var attempt = 0;
    final server = _server(() => _mission(), listed: false)
      ..on('POST', 'maps/route', (r, m) {
        attempt++;
        if (attempt == 1) return const FakeError(502, 'PROVIDER_UNAVAILABLE');
        if (attempt == 2) return {'distanceM': 1000, 'durationS': 100, 'polyline': '_p~iF'};
        return {'distanceM': 2200, 'durationS': 300, 'polyline': '_p~iF~ps|U_ulLnnqC_mqNvxq`@'};
      });
    final (store, _, navigator) = await _open(tester, server);
    store.update(() => store.draft
      ..pickup = TestPlaces.port
      ..dropoff = TestPlaces.arzeke);
    navigator.pushNamed(R.cTrajet);
    await _wait(tester);

    expect(find.text('L’itinéraire routier est indisponible. Réessaie.'), findsOneWidget);
    expect(tester.widget<Cta>(find.byWidgetPredicate((w) => w is Cta && w.text == 'Continuer')).onTap, isNull);
    expect(tester.widget<IfMap>(find.byType(IfMap)).route, isEmpty);
    await _tap(tester, 'Réessayer le calcul');
    expect(find.text('L’itinéraire routier est indisponible. Réessaie.'), findsOneWidget);
    await _tap(tester, 'Réessayer le calcul');
    expect(find.text('2,2 km · 5 min'), findsOneWidget);
    expect(tester.widget<Cta>(find.byWidgetPredicate((w) => w is Cta && w.text == 'Continuer')).onTap, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('une ancienne réponse ne remplace pas le trajet des nouvelles adresses', (tester) async {
    final first = Completer<Object?>();
    var calls = 0;
    final server = _server(() => _mission(), listed: false)
      ..on('POST', 'maps/route', (r, m) {
        calls++;
        if (calls == 1) return first.future;
        return {'distanceM': 4200, 'durationS': 600, 'polyline': '_p~iF~ps|U_ulLnnqC_mqNvxq`@'};
      });
    final (store, _, navigator) = await _open(tester, server);
    store.update(() => store.draft
      ..pickup = TestPlaces.port
      ..dropoff = TestPlaces.arzeke);
    navigator.pushNamed(R.cTrajet);
    await _wait(tester, 400);
    expect(find.text('Calcul en cours…'), findsOneWidget);
    await _tap(tester, 'Entrepôt Akpakpa');
    expect(find.text('4,2 km · 10 min'), findsOneWidget);
    first.complete({'distanceM': 99000, 'durationS': 9000, 'polyline': '_p~iF~ps|U_ulLnnqC_mqNvxq`@'});
    await _wait(tester);
    expect(find.text('4,2 km · 10 min'), findsOneWidget);
    expect(store.draft.route?.distanceM, 4200);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('marchandise et véhicule suivent le catalogue et le devis du serveur', (tester) async {
    final server = _server(() => _mission(), listed: false)
      ..on('GET', 'catalog/goods-categories', (r, m) => [
            {'id': 'g-mat', 'code': 'MATERIALS', 'status': 'ALLOWED'},
            {'id': 'g-ban', 'code': 'DANGEROUS', 'status': 'FORBIDDEN'},
          ])
      ..on('GET', 'catalog/vehicle-categories', (r, m) => [
            {'id': 'vc-van', 'code': 'VAN', 'maxPayloadKg': 1200, 'maxVolumeM3': 2},
            {'id': 'vc-truck', 'code': 'TRUCK_10T', 'maxPayloadKg': 7000, 'maxVolumeM3': 8},
          ])
      ..on('POST', 'quotes', (r, m) => {
            'id': 'q1',
            'vehicleCategory': {'code': 'TRUCK_10T'},
            'distanceM': 12345,
            'durationS': 1200,
            'price': 100000,
            'priceMin': 90000,
            'priceMax': 110000,
            'discountAmount': 0,
            'totalAmount': 100000,
            'depositAmount': 40000,
            'balanceAmount': 60000,
            'expiresAt': DateTime.now().add(const Duration(minutes: 30)).toUtc().toIso8601String(),
          });
    final (store, _, navigator) = await _open(tester, server, route: R.cMarchandise);
    store.update(() => store.draft
      ..pickup = TestPlaces.port
      ..dropoff = TestPlaces.arzeke);
    expect(find.text('DANGEROUS · interdit'), findsOneWidget);
    expect(find.text('Alimentaire'), findsNothing);
    await _tap(tester, 'Matériaux');
    // Poids et volume visibles ensemble ; le nombre de colis se tape directement.
    expect(find.text('Volume estimé'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('cargo-weight')), '1000');
    await tester.enterText(find.byKey(const ValueKey('cargo-volume')), '2,5');
    await tester.enterText(find.byKey(const ValueKey('cargo-parcels')), '100');
    await tester.pump();
    expect(store.draft.parcels, 100);
    await _tap(tester, 'Continuer');
    expect(find.text('Jusqu’à 1\u202f200 kg · 2 m³'), findsOneWidget);
    await _tap(tester, 'Camionnette');
    expect(find.textContaining('trop petit pour 1 t · 2,5 m³'), findsOneWidget);
    await _tap(tester, 'Camion 10 t bâché');
    await _tap(tester, 'Continuer');
    await _run(tester, store.priceDraft());
    expect(_body(server, 'POST', 'quotes'), containsPair('goodsCategoryId', 'g-mat'));
    expect(_body(server, 'POST', 'quotes'), containsPair('vehicleCategoryId', 'vc-truck'));
    expect(_body(server, 'POST', 'quotes'), containsPair('volumeM3', 2.5));
    expect(_body(server, 'POST', 'quotes'), containsPair('loadMeasure', 'WEIGHT'));
    expect(_body(server, 'POST', 'quotes'), containsPair('weightKg', 1000));
    expect(_body(server, 'POST', 'quotes'), containsPair('packagesCount', 100));
    navigator.pushNamed(R.cRecap);
    await _wait(tester);
    expect(find.text('12,3 km'), findsWidgets);
    expect(find.text('50 % maintenant · le solde à l’arrivée'), findsNothing);
    expect(find.text(money(40000)), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('un devis reçu après modification de la demande est refusé', (tester) async {
    final response = Completer<Object?>();
    final server = _server(() => _mission(), listed: false)
      ..on('POST', 'quotes', (r, m) => response.future);
    final (store, _, _) = await _open(tester, server);
    store.update(() => store.draft
      ..pickup = TestPlaces.port
      ..dropoff = TestPlaces.arzeke
      ..goodsCategoryId = 'g-mat'
      ..vehicleCategoryId = 'vc-truck'
      ..kg = 8000);
    final pricing = store.priceDraft();
    final rejected = expectLater(pricing, throwsA(isA<ApiException>().having((e) => e.code, 'code', 'DRAFT_CHANGED')));
    await _wait(tester, 400);
    expect(server.calls, contains('POST quotes'));
    store.update(() {
      store.draft.kg = 9000;
      store.draft.invalidateQuote();
    });
    response.complete({
      'id': 'q1',
      'vehicleCategory': {'code': 'TRUCK_10T'},
      'distanceM': 1000,
      'durationS': 100,
      'price': 100000,
      'priceMin': 90000,
      'priceMax': 110000,
      'discountAmount': 0,
      'totalAmount': 100000,
      'depositAmount': 50000,
      'balanceAmount': 50000,
      'expiresAt': DateTime.now().add(const Duration(minutes: 30)).toUtc().toIso8601String(),
    });
    await _wait(tester);
    await rejected;
    expect(store.draft.quote, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('une demande sans acompte est confirmée sans écran de paiement', (tester) async {
    final server = _server(() => _mission(status: 'SEARCHING'), listed: false)
      ..on('POST', 'quotes', (r, m) => {
            'id': 'q1',
            'vehicleCategory': {'code': 'TRUCK_10T'},
            'distanceM': 12000,
            'durationS': 1200,
            'price': 100000,
            'priceMin': 90000,
            'priceMax': 110000,
            'discountAmount': 0,
            'totalAmount': 100000,
            'depositAmount': 0,
            'balanceAmount': 100000,
            'expiresAt': DateTime.now().add(const Duration(minutes: 30)).toUtc().toIso8601String(),
          })
      ..on('POST', 'missions', (r, m) => _mission(status: 'SEARCHING'));
    final (store, _, navigator) = await _open(tester, server);
    store.update(() => store.draft
      ..pickup = TestPlaces.port
      ..dropoff = TestPlaces.arzeke
      ..goodsCategoryId = 'g-mat'
      ..vehicleCategoryId = 'vc-truck'
      ..kg = 8000
      ..recipientName = 'Aïcha Bio'
      ..recipientPhone = '0196000034');
    await _run(tester, store.priceDraft());
    navigator.pushNamed(R.cRecap);
    await _wait(tester);
    await _tap(tester, 'Confirmer la demande');
    expect(server.calls, contains('POST missions'));
    expect(server.calls.where((c) => c.contains('/payments')), isEmpty);
    expect(find.text('On cherche ton transporteur…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('commande, acompte FedaPay sur le numéro saisi, recherche, transporteur trouvé, suivi en direct', (tester) async {
    var status = 'PENDING_DEPOSIT';
    final server = _server(() => _mission(status: status), listed: false)
      ..on('POST', 'quotes', (r, m) => {
            'id': 'q1',
            'vehicleCategory': {'code': 'TRUCK_10T'},
            'suggestedCategory': {'code': 'TRUCK_10T'},
            'distanceM': 415000,
            'durationS': 21600,
            'price': 100000,
            'priceMin': 90000,
            'priceMax': 110000,
            'discountAmount': 0,
            'totalAmount': 100000,
            'depositAmount': 50000,
            'balanceAmount': 50000,
            'promoCode': null,
            'expiresAt': DateTime.now().add(const Duration(minutes: 30)).toUtc().toIso8601String(),
          })
      ..on('POST', 'missions', (r, m) => _mission())
      ..on('POST', 'missions/mi1/payments', (r, m) => _echoPayment(r))
      ..on('GET', 'payments/p1', (r, m) => _payment(operator: 'MTN', phone: '+2290166000001'));
    final (store, rt, navigator) = await _open(tester, server);
    expect(store.paymentFeeRate, 0.015, reason: 'taux lu dans GET /config');
    store.update(() => store.draft
      ..pickup = TestPlaces.port
      ..dropoff = TestPlaces.arzeke
      ..goodsCategoryId = 'g-mat'
      ..vehicleCategoryId = 'vc-truck'
      ..kg = 8000
      ..recipientName = 'Aïcha Bio'
      ..recipientPhone = '0196000034');
    await _run(tester, store.priceDraft());
    navigator.pushNamed(R.cPaiement);
    await _wait(tester);

    // Montant, frais estimés (1,5 % arrondis au franc supérieur) et total à valider.
    expect(find.text('Frais de paiement estimés'), findsOneWidget);
    expect(find.text('+ 750'), findsOneWidget);
    expect(find.text('Total à valider sur ton téléphone'), findsOneWidget);
    expect(find.text(money(50750)), findsOneWidget);
    // Prérempli avec le compte par défaut (Moov, 01 97 00 00 12).
    expect(find.text('Numéro à débiter'), findsOneWidget);
    expect(find.text('01 97 00 00 12'), findsOneWidget);
    expect(find.text('La demande de paiement arrivera sur ce numéro.'), findsOneWidget);

    // Numéro incomplet : rien ne part.
    await tester.enterText(find.byType(TextFormField), '0166');
    await tester.pump();
    await _tap(tester, 'Payer ${money(50000)}');
    expect(find.text('Le numéro doit compter 10 chiffres.'), findsOneWidget);
    expect(server.calls, isNot(contains('POST missions')));

    // Un autre opérateur et un autre numéro que ceux du compte.
    await _tap(tester, 'MTN MoMo');
    await tester.enterText(find.byType(TextFormField), '0166000001');
    await tester.pump();
    await _tap(tester, 'Payer ${money(50000)}');
    expect(_body(server, 'POST', 'missions'), containsPair('quoteId', 'q1'));
    expect(_body(server, 'POST', 'missions')['recipientPhone'], '+2290196000034');
    final pay = server.requests.lastWhere((r) => r.url.path.endsWith('missions/mi1/payments'));
    expect(pay.headers['idempotency-key'], hasLength(32));
    expect(jsonDecode(pay.body), {'purpose': 'DEPOSIT', 'operator': 'MTN', 'phone': '+2290166000001'});
    // FedaPay : le serveur a envoyé la demande au téléphone, il n'y a ni widget ni vérification à demander.
    expect(server.calls.where((c) => c.endsWith('/check')), isEmpty);
    expect(find.text('Valide le paiement'), findsOneWidget);
    expect(find.text('Une demande de paiement de ${money(50750)} a été envoyée au +229 01 66 00 00 01 (MTN MoMo). Valide-la avec ton code secret.'), findsOneWidget);
    expect(find.text('Acompte ${money(50000)} + frais de paiement ${money(750)}'), findsOneWidget);
    expect(find.text('Revenir plus tard'), findsOneWidget);

    status = 'SEARCHING';
    rt.emit(RealtimeEvent.paymentStatus, {'paymentId': 'p1', 'missionId': 'mi1', 'reference': 'PAY-1', 'purpose': 'DEPOSIT', 'status': 'SUCCEEDED', 'amount': 50000});
    await _wait(tester);
    expect(find.text('Paiement confirmé'), findsOneWidget);
    await _tap(tester, 'Continuer');
    expect(find.text('On cherche ton transporteur…'), findsOneWidget);
    expect(find.textContaining('Aperçu'), findsNothing);
    expect(store.course('mi1').serverStatus, MissionStatus.searching);

    status = 'ACCEPTED';
    rt.emit(RealtimeEvent.missionStatus, {'missionId': 'mi1', 'reference': 'MI-261201-4F7K', 'from': 'SEARCHING', 'to': 'ACCEPTED', 'actorType': 'DRIVER', 'at': _now});
    await _wait(tester, 2400);
    expect(find.text('Transporteur trouvé'), findsWidgets);
    expect(find.text('Rodrigue Hounkpè'), findsOneWidget);

    rt.emit(RealtimeEvent.missionLocation, {'missionId': 'mi1', 'lat': 6.5, 'lng': 2.5, 'target': 'PICKUP', 'distanceM': 12400, 'etaSeconds': 900});
    await _wait(tester, 400);
    expect(store.course('mi1').truck?.lat, 6.5);
    expect(find.text('13 km restants'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('secours KKiaPay : widget fermé sans payer puis rouvert ; changer de moyen ne recrée pas la course', (tester) async {
    addTearDown(() => kkiapayTestTransaction = 'tx-test');
    var quotes = 0;
    var payments = 0;
    final server = _server(() => _mission(), listed: false)
      ..on('POST', 'quotes', (r, m) => {
            'id': 'q${++quotes}',
            'vehicleCategory': {'code': 'TRUCK_10T'},
            'distanceM': 415000,
            'durationS': 21600,
            'price': 100000,
            'priceMin': 90000,
            'priceMax': 110000,
            'discountAmount': 0,
            'totalAmount': 100000,
            'depositAmount': 50000,
            'balanceAmount': 50000,
            // Le premier devis expire vite : le second essai de paiement arrive après.
            'expiresAt': DateTime.now().add(quotes == 1 ? const Duration(seconds: 2) : const Duration(minutes: 30)).toUtc().toIso8601String(),
          })
      ..on('POST', 'missions', (r, m) => _mission())
      ..on('POST', 'missions/mi1/payments', (r, m) => _payment(id: 'p${++payments}', status: 'PENDING', widget: true))
      ..on('POST', r'payments/p\d/check', (r, m) => _payment(id: 'p$payments', status: 'PENDING', widget: true))
      ..on('GET', r'payments/p\d', (r, m) => _payment(id: 'p$payments', status: 'PENDING', widget: true));
    final (store, _, navigator) = await _open(tester, server);
    store.update(() => store.draft
      ..pickup = TestPlaces.port
      ..dropoff = TestPlaces.arzeke
      ..goodsCategoryId = 'g-mat'
      ..vehicleCategoryId = 'vc-truck'
      ..kg = 8000);
    await _run(tester, store.priceDraft());
    navigator.pushNamed(R.cPaiement);
    await _wait(tester);

    // Le chargeur ferme le widget sans payer : l'écran ne reste pas en attente.
    kkiapayTestTransaction = null;
    await _tap(tester, 'Payer ${money(50000)}');
    expect(find.text('Paiement non terminé'), findsOneWidget);
    expect(find.text('Valide le paiement'), findsNothing);
    expect(find.text('Rouvrir le paiement'), findsOneWidget);

    // Rouvrir : même paiement (son widget est relu), sans nouvelle tentative.
    kkiapayTestTransaction = 'tx-test';
    await _tap(tester, 'Rouvrir le paiement');
    expect(server.calls.where((c) => c == 'POST missions/mi1/payments'), hasLength(1));
    expect(server.calls, contains('GET payments/p1'));
    expect(_body(server, 'POST', 'payments/p1/check'), {'transactionId': 'tx-test'});
    expect(find.text('Valide le paiement'), findsOneWidget);

    // Changer de moyen après expiration du devis : la course déjà créée est reprise.
    navigator.pop();
    await _wait(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2100)));
    expect(store.draft.quote!.expiresAt.isBefore(DateTime.now()), isTrue);
    await _tap(tester, 'Payer ${money(50000)}');
    expect(server.calls.where((c) => c == 'POST missions'), hasLength(1), reason: 'pas de seconde course');
    expect(server.calls.where((c) => c == 'POST missions/mi1/payments'), hasLength(2));
    final keys = {for (final r in server.requests.where((r) => r.url.path.endsWith('missions/mi1/payments'))) r.headers['idempotency-key']};
    expect(keys, hasLength(2), reason: 'nouvelle tentative : le serveur remplace le paiement resté ouvert');
    expect(find.text('Valide le paiement'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('paiement déjà en cours ou déjà confirmé (409) : l’écran suit ce paiement, pas un échec', (tester) async {
    var conflict = const FakeError(409, 'PAYMENT_IN_PROGRESS', details: {'paymentId': 'p7'});
    var p7 = 'PROCESSING';
    final server = _server(() => _mission(status: 'AT_DESTINATION', balanceAmount: 50000))
      ..on('POST', 'missions/mi1/payments', (r, m) => conflict)
      ..on('GET', 'payments/p7', (r, m) => _payment(id: 'p7', purpose: 'BALANCE', status: p7, widget: false))
      ..on('GET', 'payments/p8', (r, m) => _payment(id: 'p8', purpose: 'BALANCE', status: 'SUCCEEDED', widget: false));
    final (_, rt, navigator) = await _open(tester, server, route: R.cSolde, args: 'mi1');
    await _tap(tester, 'Payer ${money(50000)}');
    expect(find.text('Le paiement n’a pas pu démarrer'), findsNothing);
    expect(find.text('Valide le paiement'), findsOneWidget);
    expect(server.calls, contains('GET payments/p7'));
    p7 = 'SUCCEEDED';
    rt.emit(RealtimeEvent.paymentStatus, {'paymentId': 'p7', 'missionId': 'mi1', 'reference': 'PAY-1', 'purpose': 'BALANCE', 'status': 'SUCCEEDED', 'amount': 50000});
    await _wait(tester);
    expect(find.text('Paiement confirmé'), findsOneWidget);

    navigator.pop();
    await _wait(tester);
    conflict = const FakeError(409, 'PAYMENT_ALREADY_CONFIRMED', details: {'paymentId': 'p8'});
    await _tap(tester, 'Payer ${money(50000)}');
    expect(find.text('Paiement confirmé'), findsOneWidget);
    expect(find.text('Le paiement n’a pas pu démarrer'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('code du transporteur pour une course inconnue : aucune autre course n’est payée', (tester) async {
    final server = _server(() => _mission(status: 'AT_DESTINATION', balanceAmount: 50000));
    await _open(tester, server, route: R.cSoldeCode, args: 'mi404');
    await _wait(tester);
    expect(server.calls, contains('GET missions/mi404'));
    expect(find.text('Course introuvable'), findsOneWidget);
    expect(find.textContaining('Payer'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('montant dû : la commande est bloquée, le reste se paie, puis tout est réglé', (tester) async {
    var owed = 12000;
    final server = _server(() => _mission(status: 'CLOSED', outstandingAmount: owed), listed: false)
      ..on('POST', 'missions', (r, m) => FakeError(409, 'OUTSTANDING_BALANCE', details: {
            'totalAmount': owed,
            'missions': [
              {'id': 'mi1', 'reference': 'MI-261201-4F7K', 'outstandingAmount': owed},
            ],
          }))
      ..on('POST', 'missions/mi1/payments', (r, m) => _payment(purpose: 'BALANCE', amount: 12000))
      ..on('GET', 'payments/p1', (r, m) => _payment(purpose: 'BALANCE', amount: 12000));
    final (store, rt, navigator) = await _open(tester, server);
    store.update(() => store.draft
      ..pickup = TestPlaces.port
      ..dropoff = TestPlaces.arzeke
      ..goodsCategoryId = 'g-mat'
      ..vehicleCategoryId = 'vc-truck'
      ..kg = 8000);
    server.on('POST', 'quotes', (r, m) => {
          'id': 'q1',
          'vehicleCategory': {'code': 'TRUCK_10T'},
          'distanceM': 415000,
          'durationS': 21600,
          'price': 100000,
          'priceMin': 90000,
          'priceMax': 110000,
          'discountAmount': 0,
          'totalAmount': 100000,
          'depositAmount': 50000,
          'balanceAmount': 50000,
          'expiresAt': DateTime.now().add(const Duration(minutes: 30)).toUtc().toIso8601String(),
        });
    await _run(tester, store.priceDraft());
    navigator.pushNamed(R.cPaiement);
    await _wait(tester);
    await _tap(tester, 'Payer ${money(50000)}');

    expect(find.text('Un montant reste dû'), findsOneWidget);
    expect(find.text('MI-261201-4F7K'), findsOneWidget);
    await _tap(tester, 'Payer ${money(12000)}');
    expect(_body(server, 'POST', 'missions/mi1/payments'), containsPair('purpose', 'BALANCE'));

    owed = 0;
    rt.emit(RealtimeEvent.paymentStatus, {'paymentId': 'p1', 'missionId': 'mi1', 'reference': 'PAY-1', 'purpose': 'BALANCE', 'status': 'SUCCEEDED', 'amount': 12000});
    await _wait(tester);
    await _tap(tester, 'Continuer');
    expect(find.text('Tout est réglé'), findsOneWidget);
    expect(store.shipping.owed, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ajustements : l’un accepté, l’autre refusé avec un motif ; code de livraison affiché', (tester) async {
    var adjustments = [_adjustment('ad1'), _adjustment('ad2', type: 'WAITING', amount: 3000)];
    final server = _server(() => _mission(status: 'IN_TRANSIT', deliveryCode: '4821', adjustments: adjustments))
      ..on('POST', 'missions/mi1/adjustments/ad1/accept', (r, m) {
        adjustments = [_adjustment('ad1', status: 'ACCEPTED_BY_SHIPPER'), adjustments[1]];
        return adjustments[0];
      })
      ..on('POST', 'missions/mi1/adjustments/ad2/refuse', (r, m) {
        adjustments = [adjustments[0], _adjustment('ad2', type: 'WAITING', amount: 3000, status: 'PENDING_ARBITRATION')];
        return adjustments[1];
      });
    await _open(tester, server, route: R.cSuivi, args: 'mi1');
    expect(find.text('Code de livraison'), findsOneWidget);
    expect(find.byType(Dig), findsNWidgets(4));
    expect(find.text('Frais imprévus à valider'), findsOneWidget);

    await _tap(tester, 'Valider les frais imprévus');
    expect(find.text('Surpoids'), findsOneWidget);
    await tester.ensureVisible(find.text('Accepter').first);
    await tester.tap(find.text('Accepter').first);
    await _wait(tester);
    expect(server.calls, contains('POST missions/mi1/adjustments/ad1/accept'));
    expect(find.text('Accepté'), findsOneWidget);

    await _tap(tester, 'Refuser');
    await tester.enterText(find.byType(TextFormField).last, 'Le camion est arrivé en retard');
    await tester.pump();
    await _tap(tester, 'Envoyer le refus');
    expect(_body(server, 'POST', 'missions/mi1/adjustments/ad2/refuse'), {'note': 'Le camion est arrivé en retard'});
    expect(find.text('Rien à valider'), findsOneWidget);
    expect(find.text('Arbitrage ILT'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('solde sur place avec le code du transporteur, confirmé par la relecture du paiement', (tester) async {
    var paid = 'PROCESSING';
    final server = _server(() => _mission(status: 'AT_DESTINATION', deliveryCode: '4821', balanceAmount: 58000, adjustmentsAmount: 8000, adjustments: [_adjustment('ad1', status: 'ACCEPTED_BY_SHIPPER')]))
      ..on('POST', 'missions/mi1/payments', (r, m) => _payment(purpose: 'BALANCE', amount: 58000, widget: false))
      ..on('GET', 'payments/p1', (r, m) => _payment(purpose: 'BALANCE', amount: 58000, status: paid, widget: false));
    await _open(tester, server, route: R.cSolde, args: 'mi1');
    expect(find.text('Payer ${money(58000)}'), findsOneWidget);
    expect(find.text('Total à valider sur ton téléphone'), findsOneWidget);
    expect(find.text(money(58870)), findsOneWidget);

    await _tap(tester, 'Payer avec le code du transporteur');
    expect(find.text('Numéro à débiter'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'k7m2qx');
    await tester.pump();
    await _tap(tester, 'Payer ${money(58000)}');
    final body = _body(server, 'POST', 'missions/mi1/payments');
    expect(body['purpose'], 'BALANCE');
    expect(body['shortCode'], 'K7M2QX');
    expect(body['phone'], '+2290197000012', reason: 'numéro du compte par défaut, prérempli');
    expect(server.calls, isNot(contains('POST payments/p1/check')), reason: 'pas de widget : rien à vérifier');

    // Sans événement temps réel, l'écran relit le paiement.
    paid = 'SUCCEEDED';
    await _wait(tester, 5000);
    expect(find.text('Paiement confirmé'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('paiement refusé : réessayer ouvre une nouvelle tentative (nouvelle clé)', (tester) async {
    var n = 0;
    final server = _server(() => _mission(status: 'AT_DESTINATION', balanceAmount: 50000))
      ..on('POST', 'missions/mi1/payments', (r, m) => _payment(id: 'p${++n}', purpose: 'BALANCE'))
      ..on('POST', r'payments/p\d/check', (r, m) => _payment(id: 'p$n', purpose: 'BALANCE', status: 'PROCESSING'))
      ..on('GET', r'payments/p\d', (r, m) => _payment(id: 'p$n', purpose: 'BALANCE', status: 'PROCESSING'));
    final (_, rt, _) = await _open(tester, server, route: R.cSolde, args: 'mi1');
    await _tap(tester, 'Payer ${money(50000)}');
    rt.emit(RealtimeEvent.paymentStatus, {'paymentId': 'p1', 'missionId': 'mi1', 'reference': 'PAY-1', 'purpose': 'BALANCE', 'status': 'FAILED', 'amount': 50000, 'failureReason': 'solde insuffisant'});
    await _wait(tester);
    expect(find.text('Paiement refusé'), findsOneWidget);
    expect(find.textContaining('solde insuffisant'), findsOneWidget);

    await _tap(tester, 'Réessayer');
    final keys = [for (final r in server.requests.where((r) => r.url.path.endsWith('missions/mi1/payments'))) r.headers['idempotency-key']];
    expect(keys, hasLength(2));
    expect(keys.toSet(), hasLength(2));
    expect(find.text('Valide le paiement'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('acompte à relancer : le formulaire du payeur s’ouvre, puis les montants du serveur', (tester) async {
    final server = _server(() => _mission())
      ..on('POST', 'missions/mi1/payments', (r, m) => _echoPayment(r, fee: 800))
      ..on('GET', 'payments/p1', (r, m) => _payment(fee: 800, operator: 'CELTIIS', phone: '+2290164000001'));
    final (_, rt, _) = await _open(tester, server, route: R.cRecherche, args: 'mi1');
    expect(find.text('Paie l’acompte pour lancer la recherche'), findsOneWidget);
    await _tap(tester, 'Payer l’acompte');
    expect(server.calls, isNot(contains('POST missions/mi1/payments')), reason: 'pas de paiement avant le choix du numéro');
    expect(find.text('Numéro à débiter'), findsOneWidget);
    expect(find.text(money(50750)), findsOneWidget, reason: 'total estimé');

    await _tap(tester, 'Celtiis Cash');
    await tester.enterText(find.byType(TextFormField), '0164000001');
    await tester.pump();
    await _tap(tester, 'Payer ${money(50000)}');
    expect(_body(server, 'POST', 'missions/mi1/payments'), {'purpose': 'DEPOSIT', 'operator': 'CELTIIS', 'phone': '+2290164000001'});
    // Le serveur a le dernier mot sur les frais : 800 F et non les 750 F estimés.
    expect(find.text('Une demande de paiement de ${money(50800)} a été envoyée au +229 01 64 00 00 01 (Celtiis Cash). Valide-la avec ton code secret.'), findsOneWidget);
    expect(find.text('Acompte ${money(50000)} + frais de paiement ${money(800)}'), findsOneWidget);

    // Refusé : « Changer de moyen de paiement » ramène au formulaire.
    rt.emit(RealtimeEvent.paymentStatus, {'paymentId': 'p1', 'missionId': 'mi1', 'reference': 'PAY-1', 'purpose': 'DEPOSIT', 'status': 'FAILED', 'amount': 50000});
    await _wait(tester);
    await _tap(tester, 'Changer de moyen de paiement');
    expect(find.text('Numéro à débiter'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('relais ILT : annulation gratuite après l’aperçu du serveur', (tester) async {
    final server = _server(() => _mission(status: 'AWAITING_DECISION'))
      ..on('GET', 'missions/mi1/cancellation-preview', (r, m) => {'status': 'AWAITING_DECISION', 'cancellable': true, 'free': true, 'depositPaid': 50000, 'retainedAmount': 0, 'refundAmount': 50000})
      ..on('POST', 'missions/mi1/cancel', (r, m) => _mission(status: 'CANCELLED'));
    final (store, _, _) = await _open(tester, server, route: R.cRecherche, args: 'mi1');
    expect(find.text('L’équipe ILT prend le relais'), findsWidgets);
    await _tap(tester, 'Annuler gratuitement');
    expect(find.text('Remboursé sur ton compte Mobile Money. Les frais de paiement ne sont pas remboursés.'), findsOneWidget);
    await _tap(tester, 'Attente trop longue');
    await _tap(tester, 'Annuler gratuitement');
    expect(_body(server, 'POST', 'missions/mi1/cancel'), {'reason': 'WAIT_TOO_LONG'});
    expect(store.course('mi1').serverStatus, MissionStatus.cancelled);
    expect(find.text('Bonjour, Awa'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('fin de course : note envoyée, reçu PDF en préparation puis prêt, réclamation', (tester) async {
    var busy = true;
    final server = _server(() => _mission(status: 'DELIVERED', balanceAmount: 50000, timeline: {'balancePaidAt': _now, 'deliveredAt': _now}))
      ..on('POST', 'missions/mi1/rating', (r, m) => {'id': 'r1', 'missionId': 'mi1', 'direction': 'SHIPPER_TO_DRIVER', 'score': 4, 'reasons': [], 'comment': null})
      ..on('GET', 'missions/mi1/receipt', (r, m) {
        if (busy) {
          busy = false;
          return const FakeError(409, 'RESOURCE_BUSY');
        }
        return {'kind': r.url.queryParameters['kind'], 'url': 'https://s/recu.pdf', 'expiresAt': _now};
      })
      ..on('GET', 'missions/mi1/disputes', (r, m) => [])
      ..on('POST', 'missions/mi1/disputes', (r, m) => {'id': 'li1', 'reference': 'LI-261201-7K4P', 'missionId': 'mi1', 'status': 'OPEN', 'openedByRole': 'SHIPPER', 'description': 'x', 'createdAt': _now});
    final (store, _, navigator) = await _open(tester, server, route: R.cNotation, args: 'mi1');
    await _tap(tester, 'Envoyer ma note');
    expect(_body(server, 'POST', 'missions/mi1/rating'), {'score': 5, 'reasons': ['PUNCTUAL', 'CAREFUL']});
    expect(store.course('mi1').rating, 5);

    navigator.pushNamed(R.cRecu, arguments: 'mi1');
    await _wait(tester);
    await _tap(tester, 'Reçu du solde (PDF)');
    await _wait(tester, 2400);
    expect(server.calls.where((c) => c == 'GET missions/mi1/receipt'), hasLength(2));
    expect(server.requests.last.url.queryParameters['kind'], 'BALANCE');

    await _tap(tester, 'Faire une réclamation');
    await tester.enterText(find.byType(TextFormField), 'Deux cartons sont arrivés écrasés.');
    await tester.pump();
    await _tap(tester, 'Envoyer ma réclamation');
    expect(_body(server, 'POST', 'missions/mi1/disputes'), {'description': 'Deux cartons sont arrivés écrasés.'});
    await tester.pumpWidget(const SizedBox());
  });
}
