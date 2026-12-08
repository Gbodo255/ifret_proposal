// Fondations du branchement des lots 4 à 11 : client (idempotence, meta, jetons), dépôt de fichiers,
// lecture des objets du serveur, temps réel et session du magasin.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ifret/api/backend.dart';
import 'package:ifret/api/realtime.dart';
import 'package:ifret/data/store.dart';

import 'fake_server.dart';
import '../support/fakes.dart';

const _now = '2026-12-01T10:00:00.000Z';

Map<String, Object?> _place(String address) => {'address': address, 'details': null, 'location': {'lat': 6.35, 'lng': 2.43}};

Map<String, Object?> _mission({String status = 'IN_TRANSIT'}) => {
      'id': 'mi1',
      'reference': 'MI-261201-4F7K',
      'status': status,
      'scheduledAt': null,
      'pickup': {..._place('Port de Cotonou'), 'contactName': 'Koffi', 'contactPhone': '+2290197000012'},
      'dropoff': _place('Marché Arzèkè, Parakou'),
      'recipient': {'name': 'Aïcha Bio', 'phone': '+2290196000000'},
      'goods': {'categoryId': 'g-mat', 'description': null, 'loadMeasure': 'WEIGHT', 'weightKg': 8000, 'volumeM3': null, 'packagesCount': 120, 'declaredValue': null, 'isFragile': false, 'isPerishable': false, 'isRefrigerated': false},
      'options': {'loading': true, 'unloading': false, 'floorsCount': 0, 'isUrgent': false},
      'vehicleCategory': {'id': 'vc-truck', 'code': 'TRUCK_10T', 'nameKey': 'vehicle.truck'},
      'distanceM': 415000,
      'durationS': 21600,
      'routePolyline': 'abc',
      'amounts': {'price': 100000, 'priceMin': 90000, 'priceMax': 110000, 'discountAmount': 0, 'adjustmentsAmount': 8000, 'totalAmount': 108000, 'depositRate': 0.5, 'depositAmount': 50000, 'depositStatus': 'SUCCEEDED', 'balanceAmount': null, 'outstandingAmount': 0},
      'deliveryCode': '4821',
      'driver': {'id': 'd1', 'firstName': 'Rodrigue', 'lastName': 'Hounkpè', 'phone': '+2290196442018', 'photoUrl': null, 'ratingAvg': 4.8, 'ratingCount': 12},
      'vehicle': {'id': 'v1', 'plateNumber': 'AB4521RB', 'category': {'id': 'vc-truck', 'code': 'TRUCK_10T', 'nameKey': 'x'}},
      'photos': [
        {'id': 'p1', 'kind': 'PICKUP', 'url': 'https://s/p1', 'createdAt': _now},
      ],
      'adjustments': [
        {'id': 'ad1', 'missionId': 'mi1', 'type': 'OVERWEIGHT', 'amount': 8000, 'note': '600 kg en plus', 'status': 'ACCEPTED_BY_SHIPPER', 'shipperRefusalNote': null, 'arbitrationNote': null, 'shipperDecidedAt': _now, 'decidedAt': _now, 'photos': [], 'createdAt': _now},
      ],
      'timeline': {'acceptedAt': _now, 'departedAt': _now},
      'cancellation': null,
      'createdAt': _now,
    };

void main() {
  group('client', () {
    test('Idempotency-Key est envoyé quand il est donné', () async {
      final server = FakeServer()..on('POST', 'missions/mi1/payments', (r, m) => {'id': 'p1'});
      final api = server.backend();
      final key = ApiClient.newIdempotencyKey();
      await api.client.post('missions/mi1/payments', body: {'purpose': 'DEPOSIT'}, idempotencyKey: key);
      expect(server.requests.single.headers['idempotency-key'], key);
      expect(key, hasLength(32));
      expect(ApiClient.newIdempotencyKey(), isNot(key));
    });

    test('getPage rend les éléments et le meta', () async {
      final server = FakeServer()
        ..on('GET', 'missions', (r, m) => const FakePage([
              {'id': 'a'},
              {'id': 'b'},
            ], {'page': 1, 'perPage': 2, 'total': 5, 'totalPages': 3}));
      final page = await server.backend().client.getPage('missions', query: {'page': '1'});
      final typed = ApiPage([for (final i in page.items) (i as Map)['id']], page.meta);
      expect(typed.items, ['a', 'b']);
      expect(typed.total, 5);
      expect(typed.hasMore, isTrue);
      expect(ApiPage(const [], const {'nextCursor': null}).hasMore, isFalse);
      expect(ApiPage(const [], const {'unread': 3}).unread, 3);
    });

    test('les écouteurs de jetons suivent connexion, renouvellement et sortie', () async {
      final server = FakeServer()..on('POST', 'auth/refresh', (r, m) => {'accessToken': 'a2', 'refreshToken': 'r2'});
      final client = server.backend().client;
      final seen = <String?>[];
      client.tokenListeners.add(seen.add);
      await client.saveTokens(const Tokens('a1', 'r1'));
      expect(await client.refreshSession(), isTrue);
      expect(client.accessToken, 'a2');
      await client.clearTokens();
      expect(seen, ['a1', 'a2', null]);
      expect(await client.refreshSession(), isFalse);
    });

    test('uploadFile dépose le fichier sur le lien signé et rend la clé', () async {
      final server = FakeServer()
        ..on('POST', 'files/upload-url', (r, m) => {'key': 'users/u1/missions/x.jpg', 'url': 'http://minio:9000/b/x?sig=1', 'method': 'PUT', 'headers': {'content-type': 'image/jpeg'}, 'expiresAt': _now});
      final uploads = <http.Request>[];
      final api = Backend(ApiClient(
        baseUrl: 'http://api.test',
        tokenStore: MemoryTokenStore(),
        httpClient: _Router(server, uploads),
      ));
      final key = await api.uploadFile(FilePurpose.missionPhoto, [1, 2, 3], 'image/jpeg');
      expect(key, 'users/u1/missions/x.jpg');
      expect(server.lastBody('POST', 'files/upload-url'), {'purpose': 'MISSION_PHOTO', 'mimeType': 'image/jpeg', 'size': 3});
      expect(uploads.single.method, 'PUT');
      expect(uploads.single.bodyBytes, [1, 2, 3]);
    });
  });

  group('objets du serveur', () {
    test('MissionDto', () {
      final m = MissionDto.fromJson(_mission());
      expect(m.status, MissionStatus.inTransit);
      expect(m.amounts.totalAmount, 108000);
      expect(m.amounts.depositStatus, 'SUCCEEDED');
      expect(m.deliveryCode, '4821');
      expect(m.driver!.name, 'Rodrigue Hounkpè');
      expect(m.vehicle!.plateNumber, 'AB4521RB');
      expect(m.adjustments.single.status.counts, isTrue);
      expect(m.photos.single.kind, PhotoKind.pickup);
      expect(m.timeline.acceptedAt, isNotNull);
      expect(m.goods.weightKg, 8000);
      expect(MissionStatus.parse('NEW_THING'), MissionStatus.unknown);
      expect(MissionStatus.inTransit.courseStatus, CourseStatus.enRoute);
      expect(MissionStatus.awaitingDecision.courseStatus, CourseStatus.searching);
      expect(MissionStatus.balancePaid.missionStep, MissionStep.paid);
    });

    test('MissionSummaryDto, aperçu d’annulation, reçu, reste dû', () {
      final s = MissionSummaryDto.fromJson({
        'id': 'mi1', 'reference': 'MI-1', 'status': 'CLOSED', 'scheduledAt': null, 'pickupAddress': 'A', 'dropoffAddress': 'B',
        'vehicleCategory': {'id': 'v', 'code': 'VAN', 'nameKey': 'k'}, 'totalAmount': 30000, 'depositAmount': 15000, 'outstandingAmount': 5000, 'createdAt': _now,
      });
      expect(s.outstandingAmount, 5000);
      expect(s.status.isFinal, isTrue);
      final p = CancellationPreviewDto.fromJson({'status': 'ACCEPTED', 'cancellable': true, 'free': false, 'depositPaid': 50000, 'retainedAmount': 5000, 'refundAmount': 45000});
      expect((p.free, p.refundAmount), (false, 45000));
      expect(ReceiptDto.fromJson({'kind': 'DEPOSIT', 'url': 'https://r', 'expiresAt': _now}).kind, 'DEPOSIT');
      final (total, missions) = OwedMission.fromDetails({'totalAmount': 7000, 'missions': [{'id': 'mi1', 'reference': 'MI-1', 'outstandingAmount': 7000}]});
      expect(total, 7000);
      expect(missions.single.reference, 'MI-1');
    });

    test('PaymentDto : secours KKiaPay avec widget', () {
      final p = PaymentDto.fromJson({
        'id': 'pay1', 'reference': 'PAY-1', 'missionId': 'mi1', 'purpose': 'DEPOSIT', 'amount': 50000, 'gatewayFee': null, 'operator': 'MTN', 'phone': '+2290197000012',
        'channel': 'IN_APP', 'status': 'PENDING', 'failureReason': null, 'expiresAt': _now, 'confirmedAt': null, 'createdAt': _now,
        'widget': {'mode': 'WIDGET', 'publicKey': 'pk', 'sandbox': true, 'amount': 50000, 'reference': 'PAY-1', 'phone': '+2290197000012'},
      });
      expect(p.purpose, PaymentPurpose.deposit);
      expect(p.status.isFinal, isFalse);
      expect(p.widget!.reference, 'PAY-1');
      expect(p.widget!.sandbox, isTrue);
      expect(p.gateway, 'KKIAPAY', reason: 'sans le champ, un widget dit KKiaPay');
      expect((p.customerFee, p.chargedAmount), (0, 50000));
      expect(PaymentStatus.parse('TO_RECONCILE').isFinal, isFalse);
    });

    test('PaymentDto FedaPay : frais ajoutés par le serveur, pas de widget', () {
      final p = PaymentDto.fromJson({
        'id': 'pay2', 'reference': 'PAY-2', 'missionId': 'mi1', 'purpose': 'BALANCE', 'amount': 50000, 'customerFee': 750, 'chargedAmount': 50750,
        'gatewayFee': null, 'gateway': 'FEDAPAY', 'operator': 'MTN', 'phone': '+2290166000001', 'channel': 'IN_APP', 'status': 'PROCESSING',
        'failureReason': null, 'expiresAt': _now, 'confirmedAt': null, 'createdAt': _now, 'widget': null,
      });
      expect(p.status, PaymentStatus.processing);
      expect(p.widget, isNull);
      expect(p.gateway, 'FEDAPAY');
      expect((p.amount, p.customerFee, p.chargedAmount), (50000, 750, 50750));
      // Serveur plus ancien, sans les nouveaux champs : le total vaut le montant.
      final old = PaymentDto.fromJson({'id': 'pay3', 'purpose': 'DEPOSIT', 'amount': 20000, 'status': 'PENDING'});
      expect((old.customerFee, old.chargedAmount, old.gateway), (0, 20000, 'FEDAPAY'));
    });

    test('réglages de l’app et estimation des frais', () {
      final config = AppConfigDto.fromJson({'enabledOperators': ['MTN', 'CELTIIS'], 'paymentFeeRate': 0.015, 'depositRate': 0.5});
      expect(config.enabledOperators, ['mtn', 'celtiis']);
      expect(config.paymentFeeRate, 0.015);
      expect(AppConfigDto.fromJson({'enabledOperators': []}).paymentFeeRate, 0);
      // Comme le serveur : arrondi au franc supérieur, sans erreur de virgule (50 000 × 0,015 = 750).
      expect(estimatePaymentFee(50000, 0.015), 750);
      expect(estimatePaymentFee(58000, 0.015), 870);
      expect(estimatePaymentFee(12345, 0.015), 186);
      expect(estimatePaymentFee(50000, 0), 0);
    });

    test('offre, mission du transporteur, disponibilité, QR', () {
      final offer = AvailableMissionDto.fromJson({
        'dispatchId': 'dp1', 'missionId': 'mi1', 'reference': 'MI-1', 'scheduledAt': null, 'pickup': _place('Port'), 'dropoff': _place('Parakou'),
        'distanceM': 415000, 'durationS': 21600, 'driverDistanceM': 3200,
        'goods': {'categoryId': 'g', 'categoryCode': 'MATERIALS', 'categoryNameKey': 'x', 'loadMeasure': 'WEIGHT', 'weightKg': 8000, 'packagesCount': 1, 'isFragile': false, 'isPerishable': false, 'isRefrigerated': false},
        'options': {'loading': true, 'unloading': true, 'floorsCount': 0, 'isUrgent': false}, 'vehicleCategory': {'id': 'v', 'code': 'TRUCK_10T', 'nameKey': 'k'},
        'photos': [], 'driverPayoutAmount': 88000, 'expiresAt': _now, 'sentAt': _now, 'seenAt': null,
      });
      expect(offer.goods.categoryCode, 'MATERIALS');
      final mission = Mission.fromOffer(offer);
      expect(mission.isOffer, isTrue);
      expect(mission.earnings, 88000);

      final detail = DriverMissionDto.fromJson({
        ..._mission(status: 'AT_PICKUP'),
        'shipper': {'firstName': 'Koffi', 'lastName': 'Agossou', 'phone': '+2290197000012', 'ratingAvg': 4.5},
        'amounts': {'driverPayoutAmount': 88000, 'adjustmentsAmount': 8000, 'adjustmentsPayoutAmount': 7000, 'balanceAmount': null},
        'deliveryCodeAttemptsLeft': 3, 'conversationId': 'cv1', 'actualDistanceM': null, 'actualDurationS': null,
      });
      expect(detail.shipperName, 'Koffi Agossou');
      expect(detail.earnings, 95000);
      expect(Mission.fromDetail(detail).step, MissionStep.loading);

      // Liste des missions : le brut des ajustements (commission comprise) n'est pas un gain.
      Map<String, Object?> summary([Map<String, Object?> extra = const {}]) => {
            'id': 'mi1', 'reference': 'MI-1', 'status': 'DELIVERED', 'scheduledAt': null, 'pickupAddress': 'Port', 'dropoffAddress': 'Parakou',
            'vehicleCategory': {'id': 'v', 'code': 'TRUCK_10T', 'nameKey': 'k'}, 'driverPayoutAmount': 88000, 'adjustmentsAmount': 8000, ...extra,
          };
      expect(Mission.fromSummary(DriverMissionSummaryDto.fromJson(summary())).earnings, 88000);
      expect(Mission.fromSummary(DriverMissionSummaryDto.fromJson(summary({'adjustmentsPayoutAmount': 7040}))).earnings, 95040);

      final a = AvailabilityDto.fromJson({'availability': 'OFFLINE', 'eligibility': {'eligible': false, 'reasons': ['NO_VEHICLE']}, 'lastLocationAt': null});
      expect((a.availability, a.eligible), (Availability.offline, false));
      expect(a.reasons, ['NO_VEHICLE']);
      expect(PaymentQrDto.fromJson({'token': 't', 'shortCode': '482193', 'amount': 58000, 'expiresAt': _now}).shortCode, '482193');
      expect(LocationPoint(6.3, 2.4, DateTime.utc(2026, 12), speed: 3).toJson()['speed'], 3);
    });

    test('gains, relevé, retraits', () {
      final b = CarrierBalanceDto.fromJson({
        'balance': 96000, 'pendingPayoutsAmount': 0, 'minPayoutAmount': 1000,
        'earnings': {'from': _now, 'to': _now, 'groupBy': 'day', 'total': 214000, 'missionsCount': 3, 'byPeriod': [{'period': '2026-12-01', 'amount': 96000, 'missionsCount': 1}], 'byVehicle': [], 'byDriver': []},
      });
      expect(b.earnings.byPeriod.single.amount, 96000);
      expect(LedgerEntryDto.fromJson({'id': 'l', 'type': 'PAYOUT', 'amount': -50000, 'balanceAfter': 46000, 'createdAt': _now}).amount, -50000);
      final payout = PayoutDto.fromJson({'id': 'po', 'reference': 'PO-1', 'source': 'CARRIER_REQUEST', 'amount': 50000, 'fee': 0, 'status': 'REQUESTED', 'operator': 'MTN', 'payoutPhone': '+229', 'createdAt': _now});
      expect(payout.status.cancellable, isTrue);
    });

    test('messagerie, signalement, réclamation, documents légaux', () {
      final c = ConversationDto.fromJson({
        'id': 'cv1', 'kind': 'MISSION', 'missionId': 'mi1', 'unreadCount': 2, 'closedAt': null, 'createdAt': _now, 'lastMessageAt': _now,
        'lastMessage': {'id': 'ms1', 'conversationId': 'cv1', 'kind': 'TEXT', 'senderType': 'USER', 'senderUserId': 'u2', 'senderName': 'Rodrigue', 'body': 'J’arrive', 'photoUrl': null, 'createdAt': _now},
      });
      expect(c.kind, ConversationKind.mission);
      expect(c.lastMessage!.isMine('u1'), isFalse);
      expect(c.lastMessage!.isMine('u2'), isTrue);
      final r = ReportDto.fromJson({'id': 'r', 'reference': 'SIG-2612-0001', 'category': 'ACCIDENT', 'description': 'x', 'status': 'OPEN', 'photoUrls': ['u'], 'location': null, 'resolutionNote': null, 'createdAt': _now, 'resolvedAt': null});
      expect(r.status, ReportStatus.open);
      final d = DisputeDto.fromJson({'id': 'd', 'reference': 'LI-1', 'missionId': 'mi1', 'status': 'AWAITING_INFO', 'openedByRole': 'SHIPPER', 'description': 'Colis abîmé', 'createdAt': _now});
      expect(d.status, DisputeStatus.awaitingInfo);
      expect(LegalDocDto.fromJson({'type': 'TERMS', 'version': '1.0', 'publishedAt': _now, 'contentUrl': 'https://l'}).version, '1.0');
    });
  });

  group('temps réel', () {
    test('les flux typés lisent les événements', () async {
      final rt = FakeRealtime();
      final statuses = <MissionStatusEvent>[];
      final payments = <PaymentStatusEvent>[];
      final subs = [rt.missionStatus.listen(statuses.add), rt.paymentStatus.listen(payments.add)];
      rt
        ..emit(RealtimeEvent.missionStatus, {'missionId': 'mi1', 'reference': 'MI-1', 'from': 'SEARCHING', 'to': 'TO_PICKUP', 'actorType': 'DRIVER', 'at': _now})
        ..emit(RealtimeEvent.paymentStatus, {'paymentId': 'p', 'missionId': 'mi1', 'reference': 'PAY-1', 'purpose': 'DEPOSIT', 'status': 'SUCCEEDED', 'amount': 50000, 'failureReason': null})
        ..emit(RealtimeEvent.missionLocation, {'missionId': 'mi1', 'lat': 6.4, 'lng': 2.4});
      await Future<void>.delayed(Duration.zero);
      expect(statuses.single.to, MissionStatus.toPickup);
      expect(payments.single.status, PaymentStatus.succeeded);
      for (final s in subs) {
        await s.cancel();
      }
    });

    test('position : accusé du serveur, ou DISCONNECTED hors connexion', () async {
      final rt = FakeRealtime();
      final point = LocationPoint(6.3, 2.4, DateTime.utc(2026, 12));
      expect((await rt.emitLocation(point)).reason, 'DISCONNECTED');
      rt.connect();
      expect((await rt.emitLocation(point)).accepted, isTrue);
      expect(rt.sentLocations, hasLength(1));
    });

    test('le magasin se connecte à l’ouverture de session, recharge à la reconnexion, coupe à la sortie', () async {
      final server = FakeServer(profile: 'SHIPPER');
      final rt = FakeRealtime();
      final store = AppStore(api: server.backend(), realtime: rt);
      await store.login('0197000012', 'motdepasse');
      expect(rt.connected, isTrue);
      final loads = server.calls.where((c) => c == 'GET me/notifications').length;

      rt
        ..disconnect()
        ..connect();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(server.calls.where((c) => c == 'GET me/notifications').length, loads + 1);

      await store.signOut();
      expect(rt.connected, isFalse);
      expect(store.courses, isEmpty);
    });

    test('sans course, course() rend une course vide au lieu de planter', () {
      final store = AppStore(api: FakeServer().backend());
      expect(store.courses, isEmpty);
      expect(store.course(null).ref, '');
    });
  });
}

/// Envoie les appels à l'API vers le faux serveur, et note les dépôts sur le stockage.
class _Router extends http.BaseClient {
  _Router(this.server, this.uploads);
  final FakeServer server;
  final List<http.Request> uploads;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final r = request as http.Request;
    final http.Response response;
    if (r.url.host == 'api.test') {
      response = await server.handle(r);
    } else {
      uploads.add(r);
      response = http.Response('', 200);
    }
    return http.StreamedResponse(Stream.value(utf8.encode(response.body)), response.statusCode, headers: response.headers);
  }
}
