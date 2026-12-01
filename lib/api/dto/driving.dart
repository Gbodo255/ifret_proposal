// Transporteur au volant (lots 5, 6 et 8) : disponibilité, positions, offres, étapes de mission.
// Le transporteur conduit lui-même : routes `/driver/*` avec le profil CARRIER.

import 'common.dart';
import 'missions.dart';

enum Availability implements WireEnum {
  offline('OFFLINE'),
  online('ONLINE'),
  onMission('ON_MISSION'),
  unknown('');

  const Availability(this.wire);
  @override
  final String wire;
  static Availability parse(Object? raw) => parseWire(values, raw, unknown);
}

/// `GET /driver/availability`. [reasons] : pourquoi le transporteur ne peut pas passer en ligne
/// (ACCOUNT_SUSPENDED, CARRIER_NOT_ACTIVE, NO_VEHICLE, VEHICLE_DOCUMENTS_EXPIRED…).
class AvailabilityDto {
  const AvailabilityDto(this.availability, this.eligible, this.reasons, this.lastLocationAt);
  final Availability availability;
  final bool eligible;
  final List<String> reasons;
  final DateTime? lastLocationAt;

  factory AvailabilityDto.fromJson(Json j) {
    final e = asJson(j['eligibility']);
    return AvailabilityDto(Availability.parse(j['availability']), e['eligible'] == true, asStrings(e['reasons']), asDate(j['lastLocationAt']));
  }
}

/// Une position envoyée au serveur (socket `driver:location` ou `POST /driver/locations`).
class LocationPoint {
  const LocationPoint(this.lat, this.lng, this.recordedAt, {this.speed, this.heading, this.accuracy});
  final double lat;
  final double lng;
  final DateTime recordedAt;

  /// m/s.
  final double? speed;
  final double? heading;

  /// m.
  final double? accuracy;

  Json toJson() => {
        'lat': lat,
        'lng': lng,
        'speed': ?speed,
        'heading': ?heading,
        'accuracy': ?accuracy,
        'recordedAt': recordedAt.toUtc().toIso8601String(),
      };
}

/// Accusé de réception d'une position envoyée par le socket.
/// [reason] : INVALID, RATE_LIMITED, OFFLINE, OUT_OF_SERVICE_AREA, NOT_A_DRIVER, ERROR,
/// ou DISCONNECTED (côté app : socket coupé, passer par HTTP).
class LocationAck {
  const LocationAck(this.accepted, [this.reason]);
  final bool accepted;
  final String? reason;

  factory LocationAck.fromJson(Json j) => LocationAck(j['accepted'] == true, j['reason'] as String?);
}

/// Mission proposée au transporteur (`GET /driver/dispatches`, événement `dispatch:request`).
/// Aucun contact du chargeur ni du destinataire avant l'acceptation.
class AvailableMissionDto {
  const AvailableMissionDto({
    required this.dispatchId,
    required this.missionId,
    required this.reference,
    this.scheduledAt,
    required this.pickup,
    required this.dropoff,
    required this.distanceM,
    required this.durationS,
    this.driverDistanceM,
    required this.goods,
    required this.options,
    required this.vehicleCategory,
    this.photos = const [],
    required this.driverPayoutAmount,
    required this.expiresAt,
    required this.sentAt,
    this.seenAt,
  });

  /// Identifiant à utiliser pour accepter ou refuser.
  final String dispatchId;
  final String missionId;
  final String reference;

  /// Nul : course immédiate.
  final DateTime? scheduledAt;
  final MissionPlace pickup;
  final MissionPlace dropoff;
  final int distanceM;
  final int durationS;

  /// Distance à vol d'oiseau de ma dernière position au chargement.
  final int? driverDistanceM;
  final MissionGoods goods;
  final MissionOptions options;
  final CategoryRef vehicleCategory;
  final List<MissionPhotoDto> photos;

  /// Ce que gagne le transporteur (FCFA).
  final int driverPayoutAmount;

  /// Fin de la recherche : l'offre disparaît.
  final DateTime expiresAt;
  final DateTime sentAt;
  final DateTime? seenAt;

  factory AvailableMissionDto.fromJson(Json j) => AvailableMissionDto(
        dispatchId: '${j['dispatchId']}',
        missionId: '${j['missionId']}',
        reference: '${j['reference'] ?? ''}',
        scheduledAt: asDate(j['scheduledAt']),
        pickup: MissionPlace.fromJson(asJson(j['pickup'])),
        dropoff: MissionPlace.fromJson(asJson(j['dropoff'])),
        distanceM: asInt(j['distanceM']),
        durationS: asInt(j['durationS']),
        driverDistanceM: asIntOrNull(j['driverDistanceM']),
        goods: MissionGoods.fromJson(asJson(j['goods'])),
        options: MissionOptions.fromJson(asJson(j['options'])),
        vehicleCategory: CategoryRef.fromJson(asJson(j['vehicleCategory'])),
        photos: asList(j['photos'], MissionPhotoDto.fromJson),
        driverPayoutAmount: asInt(j['driverPayoutAmount']),
        expiresAt: asDateOr(j['expiresAt']),
        sentAt: asDateOr(j['sentAt']),
        seenAt: asDate(j['seenAt']),
      );
}

/// Réponse de `POST /driver/dispatches/:id/accept` : course immédiate → TO_PICKUP ; programmée → ACCEPTED.
class AcceptedDispatchDto {
  const AcceptedDispatchDto(this.dispatchId, this.missionId, this.reference, this.status, this.scheduledAt);
  final String dispatchId;
  final String missionId;
  final String reference;
  final MissionStatus status;
  final DateTime? scheduledAt;

  factory AcceptedDispatchDto.fromJson(Json j) =>
      AcceptedDispatchDto('${j['dispatchId']}', '${j['missionId']}', '${j['reference'] ?? ''}', MissionStatus.parse(j['status']), asDate(j['scheduledAt']));
}

/// Mission dans la liste du transporteur (`GET /driver/missions?scope=`).
class DriverMissionSummaryDto {
  const DriverMissionSummaryDto({
    required this.id,
    required this.reference,
    required this.status,
    this.scheduledAt,
    required this.pickupAddress,
    required this.dropoffAddress,
    required this.vehicleCategory,
    required this.driverPayoutAmount,
    required this.adjustmentsAmount,
    this.adjustmentsPayoutAmount,
    this.acceptedAt,
    this.deliveredAt,
  });
  final String id;
  final String reference;
  final MissionStatus status;
  final DateTime? scheduledAt;
  final String pickupAddress;
  final String dropoffAddress;
  final CategoryRef vehicleCategory;
  final int driverPayoutAmount;

  /// Ajustements au prix payé par le chargeur (brut, avant commission).
  final int adjustmentsAmount;

  /// Part des ajustements qui revient au transporteur (nette), si le serveur la donne.
  final int? adjustmentsPayoutAmount;
  final DateTime? acceptedAt;
  final DateTime? deliveredAt;

  factory DriverMissionSummaryDto.fromJson(Json j) => DriverMissionSummaryDto(
        id: '${j['id']}',
        reference: '${j['reference'] ?? ''}',
        status: MissionStatus.parse(j['status']),
        scheduledAt: asDate(j['scheduledAt']),
        pickupAddress: '${j['pickupAddress'] ?? ''}',
        dropoffAddress: '${j['dropoffAddress'] ?? ''}',
        vehicleCategory: CategoryRef.fromJson(asJson(j['vehicleCategory'])),
        driverPayoutAmount: asInt(j['driverPayoutAmount']),
        adjustmentsAmount: asInt(j['adjustmentsAmount']),
        adjustmentsPayoutAmount: asIntOrNull(j['adjustmentsPayoutAmount']),
        acceptedAt: asDate(j['acceptedAt']),
        deliveredAt: asDate(j['deliveredAt']),
      );
}

/// Périmètre de `GET /driver/missions`.
enum DriverMissionScope implements WireEnum {
  upcoming('UPCOMING'),
  current('CURRENT'),
  done('DONE');

  const DriverMissionScope(this.wire);
  @override
  final String wire;
}

/// Mission complète vue par le transporteur (`GET /driver/missions/:id`). Jamais le code de livraison.
class DriverMissionDto {
  const DriverMissionDto({
    required this.id,
    required this.reference,
    required this.status,
    this.scheduledAt,
    required this.pickup,
    required this.dropoff,
    required this.recipientName,
    required this.recipientPhone,
    required this.shipperName,
    this.shipperPhone,
    this.shipperRating,
    required this.goods,
    required this.options,
    required this.vehicleCategory,
    required this.distanceM,
    required this.durationS,
    this.routePolyline,
    required this.driverPayoutAmount,
    required this.adjustmentsAmount,
    required this.adjustmentsPayoutAmount,
    this.balanceAmount,
    required this.deliveryCodeAttemptsLeft,
    this.adjustments = const [],
    this.photos = const [],
    required this.timeline,
    this.cancellation,
    this.conversationId,
    this.actualDistanceM,
    this.actualDurationS,
    required this.createdAt,
  });
  final String id;
  final String reference;
  final MissionStatus status;
  final DateTime? scheduledAt;
  final MissionPlace pickup;
  final MissionPlace dropoff;
  final String recipientName;
  final String recipientPhone;
  final String shipperName;
  final String? shipperPhone;
  final double? shipperRating;
  final MissionGoods goods;
  final MissionOptions options;
  final CategoryRef vehicleCategory;
  final int distanceM;
  final int durationS;
  final String? routePolyline;
  final int driverPayoutAmount;
  final int adjustmentsAmount;

  /// Part des ajustements qui revient au transporteur.
  final int adjustmentsPayoutAmount;

  /// Solde que le chargeur doit payer à destination.
  final int? balanceAmount;
  final int deliveryCodeAttemptsLeft;
  final List<AdjustmentDto> adjustments;
  final List<MissionPhotoDto> photos;
  final MissionTimeline timeline;
  final MissionCancellation? cancellation;

  /// Chat de la mission, une fois ouvert.
  final String? conversationId;
  final int? actualDistanceM;
  final int? actualDurationS;
  final DateTime createdAt;

  /// Ce que le transporteur touche, ajustements compris.
  int get earnings => driverPayoutAmount + adjustmentsPayoutAmount;

  factory DriverMissionDto.fromJson(Json j) {
    final recipient = asJson(j['recipient']);
    final shipper = asJson(j['shipper']);
    final amounts = asJson(j['amounts']);
    return DriverMissionDto(
      id: '${j['id']}',
      reference: '${j['reference'] ?? ''}',
      status: MissionStatus.parse(j['status']),
      scheduledAt: asDate(j['scheduledAt']),
      pickup: MissionPlace.fromJson(asJson(j['pickup'])),
      dropoff: MissionPlace.fromJson(asJson(j['dropoff'])),
      recipientName: '${recipient['name'] ?? ''}',
      recipientPhone: '${recipient['phone'] ?? ''}',
      shipperName: '${shipper['firstName'] ?? ''} ${shipper['lastName'] ?? ''}'.trim(),
      shipperPhone: shipper['phone'] as String?,
      shipperRating: asDoubleOrNull(shipper['ratingAvg']),
      goods: MissionGoods.fromJson(asJson(j['goods'])),
      options: MissionOptions.fromJson(asJson(j['options'])),
      vehicleCategory: CategoryRef.fromJson(asJson(j['vehicleCategory'])),
      distanceM: asInt(j['distanceM']),
      durationS: asInt(j['durationS']),
      routePolyline: j['routePolyline'] as String?,
      driverPayoutAmount: asInt(amounts['driverPayoutAmount']),
      adjustmentsAmount: asInt(amounts['adjustmentsAmount']),
      adjustmentsPayoutAmount: asInt(amounts['adjustmentsPayoutAmount']),
      balanceAmount: asIntOrNull(amounts['balanceAmount']),
      deliveryCodeAttemptsLeft: asInt(j['deliveryCodeAttemptsLeft'], 3),
      adjustments: asList(j['adjustments'], AdjustmentDto.fromJson),
      photos: asList(j['photos'], MissionPhotoDto.fromJson),
      timeline: MissionTimeline(asJson(j['timeline'])),
      cancellation: j['cancellation'] is Map ? MissionCancellation.fromJson(j['cancellation'] as Json) : null,
      conversationId: j['conversationId'] as String?,
      actualDistanceM: asIntOrNull(j['actualDistanceM']),
      actualDurationS: asIntOrNull(j['actualDurationS']),
      createdAt: asDateOr(j['createdAt']),
    );
  }
}

/// QR et code court que le chargeur saisit pour payer le solde sur place (10 minutes, usage unique).
class PaymentQrDto {
  const PaymentQrDto(this.token, this.shortCode, this.amount, this.expiresAt);
  final String token;
  final String shortCode;
  final int amount;
  final DateTime expiresAt;

  factory PaymentQrDto.fromJson(Json j) => PaymentQrDto('${j['token']}', '${j['shortCode']}', asInt(j['amount']), asDateOr(j['expiresAt']));
}

/// Itinéraire calculé par le serveur (`POST /maps/route`).
class RouteDto {
  const RouteDto(this.distanceM, this.durationS, this.polyline);
  final int distanceM;
  final int durationS;
  final String? polyline;

  factory RouteDto.fromJson(Json j) => RouteDto(asInt(j['distanceM']), asInt(j['durationS']), j['polyline'] as String?);
}
