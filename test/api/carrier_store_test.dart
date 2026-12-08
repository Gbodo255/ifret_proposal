// Magasin du transporteur en mode serveur : disponibilité, offres en direct, étapes de mission,
// positions (temps réel puis repli HTTP), gains et retraits. Faux serveur + faux temps réel.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ifret/api/backend.dart';
import 'package:ifret/api/realtime.dart';
import 'package:ifret/data/store.dart';

import 'carrier_fake.dart';
import 'fake_server.dart';
import '../support/fakes.dart';

Future<(AppStore, CarrierBackend, FakeRealtime, FakeServer)> _signedIn({bool eligible = true}) async {
  final server = FakeServer(profile: 'CARRIER', carrierStatus: 'ACTIVE');
  final carrier = CarrierBackend(server, eligible: eligible);
  final rt = FakeRealtime();
  final store = AppStore(api: server.backend(), realtime: rt);
  await store.login('0197000012', 'motdepasse');
  return (store, carrier, rt, server);
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 20));

const _atPickup = LatLng(6.3487, 2.4313);
const _far = LatLng(6.40, 2.43);

/// Dossier tout juste approuvé : aucun véhicule n'est encore attribué au transporteur (NO_VEHICLE),
/// comme sur ifret_backend_v2. [staleGet] : la lecture de la disponibilité ne donne pas le motif.
({FakeServer server, CarrierBackend carrier, List<String?> assigned}) _withoutVehicle({bool staleGet = false}) {
  final server = FakeServer(profile: 'CARRIER', carrierStatus: 'ACTIVE');
  final carrier = CarrierBackend(server);
  final assigned = <String?>[];
  bool hasVehicle() => assigned.isNotEmpty && assigned.last != null;
  Map<String, Object?> availability({bool stale = false}) => {
        'availability': carrier.availability,
        'eligibility': {'eligible': hasVehicle() || stale, 'reasons': hasVehicle() || stale ? [] : ['NO_VEHICLE']},
        'lastLocationAt': null,
      };
  Map<String, Object?> vehicle(String id, String status) => {'id': id, 'category': {'code': 'TRUCK_10T'}, 'plateNumber': 'AB1234RB', 'payloadKg': 10000, 'status': status};
  server
    ..on('GET', 'driver/availability', (r, m) => availability(stale: staleGet))
    ..on('PUT', 'driver/availability', (r, m) {
      final wanted = (jsonDecode(r.body) as Map)['availability'];
      if (wanted == 'ONLINE' && !hasVehicle()) return const FakeError(422, 'DRIVER_NOT_ELIGIBLE', details: {'reasons': ['NO_VEHICLE']});
      carrier.availability = '$wanted';
      return availability();
    })
    ..on('GET', 'carrier/drivers', (r, m) => [
          {'id': 'dr-owner', 'isOwner': true, 'status': 'ACTIVE', 'assignedVehicle': hasVehicle() ? {'id': assigned.last} : null},
          {'id': 'dr-2', 'isOwner': false, 'status': 'ACTIVE', 'assignedVehicle': null},
        ])
    ..on('GET', 'carrier/vehicles', (r, m) => [vehicle('v0', 'RETIRED'), vehicle('v1', 'ACTIVE')])
    ..on('PUT', 'carrier/vehicles/v1/driver', (r, m) {
      assigned.add((jsonDecode(r.body) as Map)['driverId'] as String?);
      return vehicle('v1', 'ACTIVE');
    });
  return (server: server, carrier: carrier, assigned: assigned);
}

void main() {
  test('dossier tout juste approuvé : le transporteur prend son véhicule validé (NO_VEHICLE)', () async {
    final f = _withoutVehicle();
    final store = AppStore(api: f.server.backend(), realtime: FakeRealtime());
    await store.login('0197000012', 'motdepasse');
    expect(f.assigned, ['dr-owner']);
    expect(f.server.requests.lastWhere((r) => r.url.path.endsWith('/driver')).headers['x-active-profile'], 'CARRIER');
    expect(store.driving.eligible, isTrue);
    expect(store.driving.reasons, isEmpty);
    await store.setOnline(true);
    expect(store.driving.availability, Availability.online);
  });

  test('passage en ligne refusé pour NO_VEHICLE : véhicule pris, puis nouvel essai', () async {
    final f = _withoutVehicle(staleGet: true);
    final store = AppStore(api: f.server.backend(), realtime: FakeRealtime());
    await store.login('0197000012', 'motdepasse');
    expect(f.assigned, isEmpty);
    await store.setOnline(true);
    expect(f.assigned, ['dr-owner']);
    expect(store.driving.availability, Availability.online);
    expect(f.server.calls.where((c) => c == 'PUT driver/availability'), hasLength(2));
  });
  test('transporteur inéligible : le refus garde les motifs du serveur', () async {
    final (store, carrier, _, server) = await _signedIn(eligible: false);
    expect(server.calls, containsAll(['GET driver/availability', 'GET driver/dispatches', 'GET carrier/balance', 'GET carrier/payouts']));
    expect(store.driving.eligible, isFalse);
    await expectLater(store.setOnline(true), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'DRIVER_NOT_ELIGIBLE')));
    expect(store.driving.reasons, ['VEHICLE_DOCUMENTS_EXPIRED']);
    expect(store.online, isFalse);
    expect(server.requests.last.headers['x-active-profile'], 'CARRIER');

    carrier.eligible = true;
    await store.setOnline(true);
    expect(store.driving.availability, Availability.online);
    expect(store.online, isTrue);
  });

  test('offre reçue en direct puis retirée ; une autre acceptée devient la mission en cours', () async {
    final (store, carrier, rt, _) = await _signedIn();
    await store.setOnline(true);
    rt.emit(RealtimeEvent.dispatchRequest, fakeOffer(dispatchId: 'dp0', missionId: 'mi0'));
    await _settle();
    expect(store.driving.offers.single.earnings, 61600);
    expect(store.driving.offers.single.offerExpiresAt!.isAfter(DateTime.now()), isTrue);

    rt.emit(RealtimeEvent.dispatchWithdrawn, {'missionId': 'mi0', 'dispatchId': 'dp0', 'reason': 'TAKEN'});
    await _settle();
    expect(store.driving.offers, isEmpty);
    expect(store.driving.withdrawn['dp0'], 'TAKEN');

    // Trop tard : la mission est déjà prise.
    final late = Mission.fromOffer(AvailableMissionDto.fromJson(fakeOffer(dispatchId: 'dpX')));
    await expectLater(store.acceptOffer(late), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'MISSION_ALREADY_TAKEN')));

    carrier.offers = [fakeOffer()];
    await store.loadOffers();
    final mission = await store.acceptOffer(store.driving.offers.single);
    expect(mission.status, MissionStatus.toPickup);
    expect(store.driving.current!.detail!.recipientName, 'Aïcha Bio');
    expect(store.driving.availability, Availability.onMission);
    expect(store.driving.inProgress, isTrue);
  });

  test('mission programmée acceptée : elle va dans « à venir », pas en cours ; le transporteur reste en ligne', () async {
    final (store, carrier, rt, _) = await _signedIn();
    await store.setOnline(true);
    carrier
      ..scheduledAt = '2026-12-03T07:00:00.000Z'
      ..offers = [fakeOffer()];
    await store.loadOffers();
    final mission = await store.acceptOffer(store.driving.offers.single);
    expect(mission.status, MissionStatus.accepted);
    expect(store.driving.current, isNull);
    expect(store.driving.inProgress, isFalse);
    expect(store.driving.availability, Availability.online);
    expect(store.driving.upcoming.single.id, 'mi1');

    // Le serveur confirme par mission:status : rien ne passe en cours, la liste est relue.
    rt.emit(RealtimeEvent.missionStatus, {'missionId': 'mi1', 'reference': 'MI', 'from': 'SEARCHING', 'to': 'ACCEPTED', 'actorType': 'DRIVER'});
    await _settle();
    expect(store.driving.current, isNull);
    expect(store.driving.upcoming.single.status, MissionStatus.accepted);

    // Le jour venu, le transporteur l'ouvre et part : elle devient la mission en cours.
    await store.openMission('mi1');
    expect(store.driving.current!.status, MissionStatus.accepted);
  });

  test('étapes jusqu’à la livraison : trop loin, photos, ajustement, QR, code faux puis bon', () async {
    final (store, carrier, rt, server) = await _signedIn();
    carrier.offers = [fakeOffer()];
    await store.loadOffers();
    await store.acceptOffer(store.driving.offers.single);

    await expectLater(store.arrivePickup(_far), throwsA(isA<ApiException>().having((e) => distanceOf(e), 'distance', 1800)));
    await store.arrivePickup(_atPickup);
    expect(store.driving.current!.status, MissionStatus.atPickup);

    await store.declareAdjustment(AdjustmentType.overweight, 8000, '600 kg de plus', [kPhotoWithoutFile]);
    expect(server.lastBody('POST', 'driver/missions/mi1/adjustments'), {'type': 'OVERWEIGHT', 'amount': 8000, 'note': '600 kg de plus', 'photoKeys': ['missions/photo1.jpg']});
    expect(store.driving.current!.detail!.adjustments.single.status, AdjustmentStatus.pendingShipper);
    await store.withdrawAdjustment(store.driving.current!.detail!.adjustments.single);
    expect(store.driving.current!.detail!.adjustments.single.status, AdjustmentStatus.withdrawn);

    await expectLater(store.departMission(), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'PHOTOS_REQUIRED')));
    await store.addMissionPhotos(PhotoKind.pickup, [kPhotoWithoutFile, kPhotoWithoutFile]);
    expect(store.driving.current!.detail!.photos.where((p) => p.kind == PhotoKind.pickup), hasLength(2));
    await store.departMission();
    await store.arriveDestination(const LatLng(9.33, 2.6283));
    expect(store.driving.current!.detail!.balanceAmount, 35000);
    final qr = await store.paymentQr();
    expect(qr.shortCode, '7K4P2Q');

    // Le chargeur paie : le serveur le dit par mission:status.
    carrier.status = 'BALANCE_PAID';
    rt.emit(RealtimeEvent.missionStatus, {'missionId': 'mi1', 'reference': 'MI', 'from': 'AT_DESTINATION', 'to': 'BALANCE_PAID', 'actorType': 'SYSTEM'});
    await _settle();
    expect(store.driving.current!.status, MissionStatus.balancePaid);

    await store.addMissionPhotos(PhotoKind.delivery, [kPhotoWithoutFile]);
    await expectLater(store.deliverWithCode('1111'), throwsA(isA<ApiException>().having((e) => attemptsLeftOf(e), 'attemptsLeft', 2)));
    final delivered = await store.deliverWithCode('4821');
    expect(delivered.status, MissionStatus.delivered);
    expect(store.driving.inProgress, isFalse);

    await store.rateShipper('mi1', 4, reasons: ['QUICK_PAYMENT']);
    expect(carrier.rating, {'score': 4, 'reasons': ['QUICK_PAYMENT']});
  });

  test('positions : par le temps réel, puis par lots HTTP quand il est coupé', () async {
    final (store, carrier, rt, _) = await _signedIn();
    store.startTracking(() async => LocationPoint(6.35, 2.43, DateTime.now()));
    await store.reportPosition();
    expect(rt.sentLocations, isEmpty, reason: 'hors ligne : rien ne part');

    await store.setOnline(true);
    await store.reportPosition();
    expect(rt.sentLocations, hasLength(1));

    rt.disconnect();
    for (var i = 0; i < 4; i++) {
      await store.reportPosition();
    }
    expect(store.driving.pendingPoints, hasLength(4));
    expect(carrier.locations, isEmpty);
    await store.reportPosition();
    expect(carrier.locations, hasLength(5));
    expect(store.driving.pendingPoints, isEmpty);
    store.stopTracking();
    expect(store.driving.tracking, isFalse);
  });

  test('suivi demandé par deux coques successives : il ne s’arrête qu’à la dernière', () async {
    final (store, _, _, _) = await _signedIn();
    Future<LocationPoint?> source() async => LocationPoint(6.35, 2.43, DateTime.now());
    store.startTracking(source); // première coque
    store.startTracking(source); // nouvelle coque (retour à l'accueil)
    store.stopTracking(); // l'ancienne est fermée
    expect(store.driving.tracking, isTrue);
    store.pauseTracking(true);
    expect(store.driving.tracking, isFalse);
    store.pauseTracking(false);
    expect(store.driving.tracking, isTrue);
    store.stopTracking();
    expect(store.driving.tracking, isFalse);
    store.stopTracking(); // en trop : sans effet
    store.startTracking(source);
    expect(store.driving.tracking, isTrue);
    store.stopTracking();
  });

  test('positions envoyées au plus toutes les 4 s (le serveur en refuse une sous 3 s)', () {
    expect(kLocationInterval, greaterThanOrEqualTo(const Duration(seconds: 4)));
  });

  test('gains, relevé, retrait (clé d’idempotence) puis annulation', () async {
    final (store, carrier, rt, server) = await _signedIn();
    expect(store.driving.balance!.balance, 54208);
    expect(store.driving.balance!.earnings.byPeriod, hasLength(2));
    await store.loadLedger();
    expect(store.driving.ledger.single.type, 'MISSION_EARNING');

    await expectLater(store.requestPayout(500, 'k1'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'PAYOUT_BELOW_MINIMUM')));
    final payout = await store.requestPayout(50000, 'k2');
    expect(server.requests.lastWhere((r) => r.method == 'POST' && r.url.path.endsWith('carrier/payouts')).headers['idempotency-key'], 'k2');
    expect(store.driving.payouts.first.status, PayoutStatus.requested);
    expect(store.driving.balance!.balance, 4208);

    await store.cancelPayout(payout);
    expect(store.driving.payouts.first.status, PayoutStatus.cancelled);
    expect(store.driving.balance!.balance, 54208);

    // carrier:balance : les gains et le relevé sont relus.
    final reads = server.calls.where((c) => c == 'GET carrier/ledger').length;
    rt.emit(RealtimeEvent.carrierBalance, {'balance': 60000, 'entry': {'type': 'ADMIN_CREDIT', 'amount': 5792}});
    await _settle();
    expect(server.calls.where((c) => c == 'GET carrier/ledger').length, reads + 1);
    expect(carrier.balance, 54208);
  });

  test('annulation transporteur : la mission repart en recherche', () async {
    final (store, carrier, _, server) = await _signedIn();
    carrier.offers = [fakeOffer()];
    await store.loadOffers();
    await store.acceptOffer(store.driving.offers.single);
    await store.cancelDriverMission('VEHICLE_ISSUE');
    expect(server.lastBody('POST', 'driver/missions/mi1/cancel'), {'reason': 'VEHICLE_ISSUE'});
    expect(store.driving.current, isNull);
  });

  test('reprise : la mission en cours est rechargée à la connexion', () async {
    final server = FakeServer(profile: 'CARRIER', carrierStatus: 'ACTIVE');
    CarrierBackend(server).status = 'IN_TRANSIT';
    final store = AppStore(api: server.backend(), realtime: FakeRealtime());
    await store.login('0197000012', 'motdepasse');
    expect(store.driving.current!.status, MissionStatus.inTransit);
    expect(store.driving.current!.detail, isNotNull);
  });

  test('mission confiée par ILT : mission:status la fait apparaître', () async {
    final (store, carrier, rt, _) = await _signedIn();
    expect(store.driving.current, isNull);
    carrier.status = 'TO_PICKUP';
    rt.emit(RealtimeEvent.missionStatus, {'missionId': 'mi1', 'reference': 'MI', 'from': 'SEARCHING', 'to': 'TO_PICKUP', 'actorType': 'ADMIN'});
    await _settle();
    expect(store.driving.current!.status, MissionStatus.toPickup);
    expect(store.driving.inProgress, isTrue);
  });
}
