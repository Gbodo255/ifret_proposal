// Routes du transporteur sur le faux serveur : une mission qui avance comme dans
// ifret_backend_v2 (full-journey.int-spec.ts), avec les mêmes refus.
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'fake_server.dart';

const kNow = '2026-12-01T10:00:00.000Z';

Map<String, Object?> _place(String address, double lat, double lng) => {'address': address, 'details': null, 'location': {'lat': lat, 'lng': lng}};

/// Offre telle que `GET /driver/dispatches` et `dispatch:request` la rendent.
Map<String, Object?> fakeOffer({String dispatchId = 'dp1', String missionId = 'mi1', int payout = 61600, Duration expiresIn = const Duration(seconds: 45)}) => {
      'dispatchId': dispatchId,
      'missionId': missionId,
      'reference': 'MI-261201-4F7K',
      'scheduledAt': null,
      'pickup': _place('Port autonome de Cotonou', 6.3486, 2.4313),
      'dropoff': _place('Marché Arzèkè, Parakou', 9.33, 2.6283),
      'distanceM': 415000,
      'durationS': 25200,
      'driverDistanceM': 3200,
      'goods': {'categoryId': 'g-mat', 'categoryCode': 'MATERIALS', 'loadMeasure': 'WEIGHT', 'weightKg': 6000, 'packagesCount': 80, 'isFragile': false},
      'options': {'loading': true, 'unloading': false, 'floorsCount': 0, 'isUrgent': false},
      'vehicleCategory': {'id': 'vc-truck', 'code': 'TRUCK_10T', 'nameKey': 'vehicle.truck'},
      'photos': [],
      'driverPayoutAmount': payout,
      'expiresAt': DateTime.now().add(expiresIn).toUtc().toIso8601String(),
      'sentAt': kNow,
      'seenAt': null,
    };

/// Faux serveur du transporteur : état de la mission, photos, ajustements, code, gains, retraits.
class CarrierBackend {
  CarrierBackend(this.server, {this.eligible = true, this.code = '4821', this.balance = 54208}) {
    _routes();
  }

  final FakeServer server;
  bool eligible;
  final String code;
  int balance;

  String availability = 'OFFLINE';
  List<Map<String, Object?>> offers = [];
  String? status;
  int attempts = 0;
  final photos = <String, int>{'PICKUP': 0, 'DELIVERY': 0};
  final adjustments = <Map<String, Object?>>[];
  final payouts = <Map<String, Object?>>[];
  final locations = <Map<String, Object?>>[];
  Map<String, Object?>? rating;
  String? cancelReason;

  /// Mission programmée : l'acceptation la laisse ACCEPTED (à venir), le transporteur reste en ligne.
  String? scheduledAt;

  Map<String, dynamic> _body(http.Request r) => r.body.isEmpty ? {} : jsonDecode(r.body) as Map<String, dynamic>;

  Map<String, Object?> _availability() => {
        'availability': availability,
        'eligibility': {'eligible': eligible, 'reasons': eligible ? [] : ['VEHICLE_DOCUMENTS_EXPIRED']},
        'lastLocationAt': null,
      };

  int get _adjustmentsAmount => adjustments.where((a) => a['status'] == 'ACCEPTED_BY_SHIPPER').fold(0, (s, a) => s + (a['amount']! as int));

  Map<String, Object?> mission() => {
        'id': 'mi1',
        'reference': 'MI-261201-4F7K',
        'status': status,
        'scheduledAt': scheduledAt,
        'pickup': {..._place('Port autonome de Cotonou', 6.3486, 2.4313), 'contactName': 'Koffi', 'contactPhone': '+2290197000012'},
        'dropoff': _place('Marché Arzèkè, Parakou', 9.33, 2.6283),
        'recipient': {'name': 'Aïcha Bio', 'phone': '+2290196000034'},
        'shipper': {'firstName': 'Koffi', 'lastName': 'Agossou', 'phone': '+2290197000012', 'ratingAvg': 4.6},
        'goods': {'categoryId': 'g-mat', 'categoryCode': 'MATERIALS', 'loadMeasure': 'WEIGHT', 'weightKg': 6000, 'packagesCount': 80},
        'options': {'loading': true, 'unloading': false, 'floorsCount': 0, 'isUrgent': false},
        'vehicleCategory': {'id': 'vc-truck', 'code': 'TRUCK_10T', 'nameKey': 'vehicle.truck'},
        'distanceM': 415000,
        'durationS': 25200,
        'routePolyline': null,
        'amounts': {
          'driverPayoutAmount': 61600,
          'adjustmentsAmount': _adjustmentsAmount,
          'adjustmentsPayoutAmount': (_adjustmentsAmount * .88).round(),
          'balanceAmount': status == 'AT_DESTINATION' || status == 'BALANCE_PAID' ? 35000 + _adjustmentsAmount : null,
        },
        'deliveryCodeAttemptsLeft': 3 - attempts,
        'adjustments': adjustments,
        'photos': [
          for (final kind in photos.keys)
            for (var i = 0; i < photos[kind]!; i++) {'id': '$kind$i', 'kind': kind, 'url': 'https://files.test/$kind$i.jpg', 'createdAt': kNow},
        ],
        'timeline': {'acceptedAt': kNow},
        'cancellation': null,
        'conversationId': 'cv1',
        'createdAt': kNow,
      };

  Map<String, Object?> summary() => {
        'id': 'mi1',
        'reference': 'MI-261201-4F7K',
        'status': status,
        'scheduledAt': scheduledAt,
        'pickupAddress': 'Port autonome de Cotonou',
        'dropoffAddress': 'Marché Arzèkè, Parakou',
        'vehicleCategory': {'id': 'vc-truck', 'code': 'TRUCK_10T', 'nameKey': 'x'},
        'driverPayoutAmount': 61600,
        'adjustmentsAmount': _adjustmentsAmount,
        'acceptedAt': kNow,
        'deliveredAt': status == 'DELIVERED' ? kNow : null,
      };

  Object? _step(String from, String to) {
    if (status != from) return const FakeError(409, 'INVALID_MISSION_TRANSITION');
    status = to;
    return mission();
  }

  void _routes() {
    final s = server;
    var uploads = 0;
    s.on('POST', 'files/upload-url', (r, m) {
      uploads++;
      return {'key': 'missions/photo$uploads.jpg', 'url': 'http://files.test/up/photo$uploads', 'method': 'PUT', 'headers': {'content-type': 'image/jpeg'}, 'expiresAt': kNow};
    });
    s.on('PUT', '/up/.+', (r, m) => http.Response('', 200));
    s.on('GET', 'driver/availability', (r, m) => _availability());
    s.on('PUT', 'driver/availability', (r, m) {
      final wanted = _body(r)['availability'];
      if (wanted == 'ONLINE' && !eligible) {
        return const FakeError(422, 'DRIVER_NOT_ELIGIBLE', details: {'reasons': ['VEHICLE_DOCUMENTS_EXPIRED']});
      }
      if (availability != 'ON_MISSION') availability = '$wanted';
      return _availability();
    });
    s.on('POST', 'driver/locations', (r, m) {
      final points = (_body(r)['points'] as List).cast<Map<String, Object?>>();
      locations.addAll(points);
      return {'accepted': points.length, 'rejected': []};
    });
    s.on('GET', 'driver/dispatches', (r, m) => offers);
    s.on('POST', 'driver/dispatches/([^/]+)/accept', (r, m) {
      final offer = offers.where((o) => o['dispatchId'] == m[1]).firstOrNull;
      if (offer == null) return const FakeError(409, 'MISSION_ALREADY_TAKEN');
      offers.remove(offer);
      // Comme driver-dispatches.service.ts : une mission immédiate part aussitôt vers le chargement.
      status = scheduledAt == null ? 'TO_PICKUP' : 'ACCEPTED';
      if (scheduledAt == null) availability = 'ON_MISSION';
      return {'dispatchId': m[1], 'missionId': offer['missionId'], 'reference': offer['reference'], 'status': status, 'scheduledAt': scheduledAt};
    });
    s.on('POST', 'driver/dispatches/([^/]+)/decline', (r, m) {
      offers.removeWhere((o) => o['dispatchId'] == m[1]);
      return {'dispatchId': m[1], 'status': 'DECLINED'};
    });
    s.on('GET', 'driver/missions', (r, m) {
      final scope = r.url.queryParameters['scope'];
      final current = status != null && ['TO_PICKUP', 'AT_PICKUP', 'IN_TRANSIT', 'AT_DESTINATION', 'BALANCE_PAID'].contains(status);
      final done = status == 'DELIVERED' || status == 'CLOSED';
      final items = switch (scope) {
        'CURRENT' when current => [summary()],
        'UPCOMING' when status == 'ACCEPTED' => [summary()],
        'DONE' when done => [summary()],
        _ => <Object?>[],
      };
      return FakePage(items, {'page': 1, 'perPage': 20, 'total': items.length, 'totalPages': 1});
    });
    s.on('GET', 'driver/missions/mi1', (r, m) => status == null ? const FakeError(404, 'NOT_FOUND') : mission());
    s.on('POST', 'driver/missions/mi1/arrive-pickup', (r, m) {
      final b = _body(r);
      if (((b['lat'] as num) - 6.3486).abs() > .01) return const FakeError(422, 'NOT_AT_LOCATION', details: {'distanceM': 1800, 'geofenceM': 300});
      return _step('TO_PICKUP', 'AT_PICKUP');
    });
    s.on('POST', 'driver/missions/mi1/photos', (r, m) {
      final b = _body(r);
      final kind = '${b['kind']}';
      photos[kind] = photos[kind]! + (b['fileKeys'] as List).length;
      return [
        for (var i = 0; i < photos[kind]!; i++) {'id': '$kind$i', 'kind': kind, 'url': 'https://files.test/$kind$i.jpg', 'createdAt': kNow},
      ];
    });
    s.on('POST', 'driver/missions/mi1/adjustments', (r, m) {
      final b = _body(r);
      if ((b['amount'] as int) > 50000) return const FakeError(422, 'ADJUSTMENT_TOO_HIGH');
      final a = {
        'id': 'ad${adjustments.length + 1}',
        'missionId': 'mi1',
        'type': b['type'],
        'amount': b['amount'],
        'note': b['note'],
        'status': 'PENDING_SHIPPER',
        'photos': [],
        'createdAt': kNow,
      };
      adjustments.add(a);
      return a;
    });
    s.on('DELETE', 'driver/missions/mi1/adjustments/([^/]+)', (r, m) {
      final a = adjustments.firstWhere((a) => a['id'] == m[1]);
      a['status'] = 'WITHDRAWN';
      return a;
    });
    s.on('POST', 'driver/missions/mi1/depart', (r, m) {
      if (photos['PICKUP']! < 2) return const FakeError(422, 'PHOTOS_REQUIRED', details: {'kind': 'PICKUP', 'required': 2, 'uploaded': 0});
      return _step('AT_PICKUP', 'IN_TRANSIT');
    });
    s.on('POST', 'driver/missions/mi1/arrive-destination', (r, m) => _step('IN_TRANSIT', 'AT_DESTINATION'));
    s.on('GET', 'driver/missions/mi1/payment-qr', (r, m) => {
          'token': 'qr-token-signed',
          'shortCode': '7K4P2Q',
          'amount': 35000 + _adjustmentsAmount,
          'expiresAt': DateTime.now().add(const Duration(minutes: 10)).toUtc().toIso8601String(),
        });
    s.on('POST', 'driver/missions/mi1/deliver', (r, m) {
      if (status != 'BALANCE_PAID') return const FakeError(409, 'INVALID_MISSION_TRANSITION');
      if (attempts >= 3) return const FakeError(423, 'DELIVERY_CODE_LOCKED');
      if (photos['DELIVERY']! < 1) return const FakeError(422, 'PHOTOS_REQUIRED', details: {'kind': 'DELIVERY', 'required': 1, 'uploaded': 0});
      if (_body(r)['code'] != code) {
        attempts++;
        if (attempts >= 3) return const FakeError(423, 'DELIVERY_CODE_LOCKED');
        return FakeError(422, 'INVALID_DELIVERY_CODE', details: {'attemptsLeft': 3 - attempts});
      }
      status = 'DELIVERED';
      availability = 'ONLINE';
      return mission();
    });
    s.on('POST', 'driver/missions/mi1/rating', (r, m) {
      rating = _body(r);
      return {'id': 'rt1', 'missionId': 'mi1', 'direction': 'DRIVER_TO_SHIPPER', 'score': rating!['score'], 'reasons': rating!['reasons'] ?? [], 'comment': null};
    });
    s.on('POST', 'driver/missions/mi1/cancel', (r, m) {
      cancelReason = '${_body(r)['reason']}';
      status = 'SEARCHING';
      availability = 'ONLINE';
      return summary();
    });
    s.on('GET', 'carrier/balance', (r, m) => {
          'balance': balance,
          'pendingPayoutsAmount': payouts.where((p) => p['status'] == 'REQUESTED').fold(0, (t, p) => t + (p['amount']! as int)),
          'minPayoutAmount': 1000,
          'earnings': {
            'from': r.url.queryParameters['from'],
            'to': kNow,
            'groupBy': r.url.queryParameters['groupBy'] ?? 'day',
            'total': 54208,
            'missionsCount': 1,
            'byPeriod': [
              {'period': '2026-11-29', 'amount': 20000, 'missionsCount': 1},
              {'period': '2026-12-01', 'amount': 34208, 'missionsCount': 1},
            ],
          },
        });
    s.on('GET', 'carrier/ledger', (r, m) => const FakePage([
          {'id': 'l1', 'type': 'MISSION_EARNING', 'amount': 54208, 'balanceAfter': 54208, 'missionId': 'mi0', 'missionReference': 'MI-261130-AAAA', 'createdAt': kNow},
        ], {'page': 1, 'perPage': 50, 'total': 1, 'totalPages': 1}));
    s.on('GET', 'carrier/payouts', (r, m) => FakePage(payouts, {'page': 1, 'perPage': 20, 'total': payouts.length, 'totalPages': 1}));
    s.on('POST', 'carrier/payouts', (r, m) {
      if (r.headers['idempotency-key'] == null) return const FakeError(400, 'IDEMPOTENCY_KEY_REQUIRED');
      final amount = _body(r)['amount'] as int;
      if (amount < 1000) return const FakeError(422, 'PAYOUT_BELOW_MINIMUM');
      if (amount > balance) return const FakeError(422, 'INSUFFICIENT_BALANCE');
      balance -= amount;
      final p = {'id': 'po${payouts.length + 1}', 'reference': 'PO-261201-000${payouts.length + 1}', 'amount': amount, 'fee': 0, 'status': 'REQUESTED', 'operator': 'MOOV', 'payoutPhone': '+2290197000012', 'createdAt': kNow};
      payouts.insert(0, p);
      return p;
    });
    s.on('POST', 'carrier/payouts/([^/]+)/cancel', (r, m) {
      final p = payouts.firstWhere((p) => p['id'] == m[1]);
      p['status'] = 'CANCELLED';
      balance += p['amount']! as int;
      return p;
    });
  }
}
