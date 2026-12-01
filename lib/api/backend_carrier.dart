import 'backend.dart';

/// Appels du transporteur pour les lots 5, 6, 8 et 9 : disponibilité (`/driver/availability`),
/// positions (`POST /driver/locations`, en secours du temps réel), offres (`/driver/dispatches`),
/// étapes de mission (`/driver/missions/:id/...`), QR du solde, notation du chargeur, annulation,
/// gains (`/carrier/balance`, `/carrier/ledger`) et retraits (`/carrier/payouts`).
///
/// Profil : `ApiProfile.carrier` (le transporteur conduit lui-même, pas de profil DRIVER).
/// Retraits : `idempotencyKey` obligatoire.
extension BackendCarrier on Backend {
  static const _p = ApiProfile.carrier;

  String _day(DateTime d) => d.toUtc().toIso8601String();

  // ───────────── Disponibilité et positions ─────────────

  Future<AvailabilityDto> availability() async => AvailabilityDto.fromJson(await client.get('driver/availability', profile: _p) as Json);

  /// 422 DRIVER_NOT_ELIGIBLE avec `details.reasons` ; 409 pendant une mission.
  Future<AvailabilityDto> setAvailability(bool online) async => AvailabilityDto.fromJson(
        await client.put('driver/availability', profile: _p, body: {'availability': online ? Availability.online.wire : Availability.offline.wire}) as Json,
      );

  /// Envoie 1 à 20 positions quand le temps réel est coupé. Rend le nombre de points gardés.
  Future<int> sendLocations(List<LocationPoint> points) async {
    final data = await client.post('driver/locations', profile: _p, body: {'points': [for (final p in points) p.toJson()]});
    return asInt(asJson(data)['accepted']);
  }

  // ───────────── Offres ─────────────

  Future<List<AvailableMissionDto>> dispatches() async => asList(await client.get('driver/dispatches', profile: _p), AvailableMissionDto.fromJson);

  /// 409 MISSION_ALREADY_TAKEN si un autre transporteur a été plus rapide.
  Future<AcceptedDispatchDto> acceptDispatch(String dispatchId) async =>
      AcceptedDispatchDto.fromJson(await client.post('driver/dispatches/$dispatchId/accept', profile: _p) as Json);

  Future<void> declineDispatch(String dispatchId) => client.post('driver/dispatches/$dispatchId/decline', profile: _p);

  // ───────────── Missions ─────────────

  Future<ApiPage<DriverMissionSummaryDto>> driverMissions(DriverMissionScope scope, {int page = 1, int perPage = 20}) async {
    final r = await client.getPage('driver/missions', profile: _p, query: {'scope': scope.wire, 'page': '$page', 'perPage': '$perPage'});
    return ApiPage([for (final m in r.items) DriverMissionSummaryDto.fromJson(m as Json)], r.meta);
  }

  Future<DriverMissionDto> driverMission(String id) async => DriverMissionDto.fromJson(await client.get('driver/missions/$id', profile: _p) as Json);

  Future<DriverMissionDto> _step(String id, String action, [Object? body]) async =>
      DriverMissionDto.fromJson(await client.post('driver/missions/$id/$action', profile: _p, body: body) as Json);

  /// Mission programmée : « Je pars » (ACCEPTED → TO_PICKUP).
  Future<DriverMissionDto> startMission(String id) => _step(id, 'start');

  /// 422 NOT_AT_LOCATION (`details.distanceM`, `geofenceM`) trop loin du chargement.
  Future<DriverMissionDto> arrivePickup(String id, LatLng at) => _step(id, 'arrive-pickup', at.toJson());

  /// 422 PHOTOS_REQUIRED sans assez de photos du chargement.
  Future<DriverMissionDto> depart(String id) => _step(id, 'depart');

  Future<DriverMissionDto> arriveDestination(String id, LatLng at) => _step(id, 'arrive-destination', at.toJson());

  /// 422 INVALID_DELIVERY_CODE (`details.attemptsLeft`), 423 DELIVERY_CODE_LOCKED, 422 PHOTOS_REQUIRED.
  Future<DriverMissionDto> deliver(String id, String code, {LatLng? at}) => _step(id, 'deliver', {'code': code, 'location': ?at?.toJson()});

  /// Photos PICKUP (au chargement) ou DELIVERY (à destination), déjà déposées (MISSION_PHOTO).
  Future<List<MissionPhotoDto>> addMissionPhotos(String id, PhotoKind kind, List<String> fileKeys, {LatLng? at}) async => asList(
        await client.post('driver/missions/$id/photos', profile: _p, body: {'kind': kind.wire, 'fileKeys': fileKeys, 'location': ?at?.toJson()}),
        MissionPhotoDto.fromJson,
      );

  /// 422 ADJUSTMENT_TOO_HIGH au-delà du plafond. [photoKeys] : 1 à 4 preuves.
  Future<AdjustmentDto> declareAdjustment(String id, AdjustmentType type, int amount, String note, List<String> photoKeys) async => AdjustmentDto.fromJson(
        await client.post('driver/missions/$id/adjustments', profile: _p, body: {'type': type.wire, 'amount': amount, 'note': note, 'photoKeys': photoKeys}) as Json,
      );

  Future<AdjustmentDto> withdrawAdjustment(String id, String adjustmentId) async =>
      AdjustmentDto.fromJson(await client.delete('driver/missions/$id/adjustments/$adjustmentId', profile: _p) as Json);

  /// 422 BALANCE_NOT_DUE tant qu'un ajustement attend, PAYMENT_NOT_DUE si rien n'est dû.
  Future<PaymentQrDto> paymentQr(String id) async => PaymentQrDto.fromJson(await client.get('driver/missions/$id/payment-qr', profile: _p) as Json);

  Future<void> rateShipper(String id, RatingRequest rating) => client.post('driver/missions/$id/rating', profile: _p, body: rating.toJson());

  /// Avant le chargement : la mission repart en recherche ; au chargement : annulée (note exigée).
  Future<void> cancelDriverMission(String id, String reason, {String? note}) =>
      client.post('driver/missions/$id/cancel', profile: _p, body: {'reason': reason, if (note != null && note.trim().isNotEmpty) 'note': note.trim()});

  // ───────────── Gains et retraits ─────────────

  /// [groupBy] : day, week ou month. Par défaut, les 30 derniers jours.
  Future<CarrierBalanceDto> carrierBalance({DateTime? from, DateTime? to, String groupBy = 'day'}) async => CarrierBalanceDto.fromJson(await client.get('carrier/balance', profile: _p, query: {
        'groupBy': groupBy,
        if (from != null) 'from': _day(from),
        if (to != null) 'to': _day(to),
      }) as Json);

  Future<ApiPage<LedgerEntryDto>> ledger({int page = 1, int perPage = 20}) async {
    final r = await client.getPage('carrier/ledger', profile: _p, query: {'page': '$page', 'perPage': '$perPage'});
    return ApiPage([for (final e in r.items) LedgerEntryDto.fromJson(e as Json)], r.meta);
  }

  Future<ApiPage<PayoutDto>> payouts({int page = 1, int perPage = 20}) async {
    final r = await client.getPage('carrier/payouts', profile: _p, query: {'page': '$page', 'perPage': '$perPage'});
    return ApiPage([for (final e in r.items) PayoutDto.fromJson(e as Json)], r.meta);
  }

  /// 422 PAYOUT_BELOW_MINIMUM, INSUFFICIENT_BALANCE, PAYOUT_ACCOUNT_REQUIRED.
  /// Rejouer la même [idempotencyKey] ne crée pas un second retrait.
  Future<PayoutDto> requestPayout(int amount, String idempotencyKey) async =>
      PayoutDto.fromJson(await client.post('carrier/payouts', profile: _p, body: {'amount': amount}, idempotencyKey: idempotencyKey) as Json);

  Future<PayoutDto> cancelPayout(String id) async => PayoutDto.fromJson(await client.post('carrier/payouts/$id/cancel', profile: _p) as Json);
}
