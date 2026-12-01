// Courses vues par le chargeur (lots 6 à 9) : commande, suivi, ajustements, annulation, reçu, notation.
// Contrat : ifret_backend_v2/src/modules/missions/mission.dto.ts (l'OpenAPI mélange certains noms
// avec les vues admin : la source fait foi).

import 'common.dart';

/// Statut d'une course côté serveur (`mission-status.ts`).
enum MissionStatus implements WireEnum {
  pendingDeposit('PENDING_DEPOSIT'),
  searching('SEARCHING'),
  awaitingDecision('AWAITING_DECISION'),
  accepted('ACCEPTED'),
  toPickup('TO_PICKUP'),
  atPickup('AT_PICKUP'),
  inTransit('IN_TRANSIT'),
  atDestination('AT_DESTINATION'),
  balancePaid('BALANCE_PAID'),
  delivered('DELIVERED'),
  closed('CLOSED'),
  cancelled('CANCELLED'),
  expired('EXPIRED'),
  disputed('DISPUTED'),
  unknown('');

  const MissionStatus(this.wire);
  @override
  final String wire;

  static MissionStatus parse(Object? raw) => parseWire(values, raw, unknown);

  /// Plus rien ne bougera.
  bool get isFinal => this == closed || this == cancelled || this == expired;

  /// Un transporteur est engagé et la marchandise n'est pas encore livrée.
  bool get hasDriver => index >= accepted.index && index <= balancePaid.index;

  /// En attente d'un transporteur (recherche, ou décision de l'équipe ILT).
  bool get isLooking => this == searching || this == awaitingDecision;

  /// Course en cours, du paiement de l'acompte à la livraison.
  bool get isOngoing => index <= balancePaid.index || this == disputed;
}

enum AdjustmentType implements WireEnum {
  overweight('OVERWEIGHT'),
  waiting('WAITING'),
  extraPackages('EXTRA_PACKAGES'),
  other('OTHER'),
  unknown('');

  const AdjustmentType(this.wire);
  @override
  final String wire;
  static AdjustmentType parse(Object? raw) => parseWire(values, raw, unknown);
}

enum AdjustmentStatus implements WireEnum {
  pendingShipper('PENDING_SHIPPER'),
  acceptedByShipper('ACCEPTED_BY_SHIPPER'),
  pendingArbitration('PENDING_ARBITRATION'),
  approvedByAdmin('APPROVED_BY_ADMIN'),
  rejectedByAdmin('REJECTED_BY_ADMIN'),
  withdrawn('WITHDRAWN'),
  unknown('');

  const AdjustmentStatus(this.wire);
  @override
  final String wire;
  static AdjustmentStatus parse(Object? raw) => parseWire(values, raw, unknown);

  /// Compté dans le prix (accepté par le chargeur ou validé par ILT).
  bool get counts => this == acceptedByShipper || this == approvedByAdmin;

  /// Pas encore décidé : bloque le paiement du solde.
  bool get pending => this == pendingShipper || this == pendingArbitration;
}

enum PhotoKind implements WireEnum {
  goods('GOODS'),
  pickup('PICKUP'),
  delivery('DELIVERY'),
  adjustment('ADJUSTMENT'),
  report('REPORT'),
  unknown('');

  const PhotoKind(this.wire);
  @override
  final String wire;
  static PhotoKind parse(Object? raw) => parseWire(values, raw, unknown);
}

/// Motifs d'annulation proposés au chargeur.
const shipperCancelReasons = ['DATE_CHANGED', 'WAIT_TOO_LONG', 'REQUEST_ERROR', 'OTHER_SOLUTION_FOUND', 'OTHER'];

/// Motifs d'annulation proposés au transporteur. OTHER et une annulation au chargement exigent une note.
const driverCancelReasons = ['DRIVER_UNAVAILABLE', 'VEHICLE_ISSUE', 'NON_COMPLIANT_GOODS', 'WAIT_TOO_LONG', 'OTHER'];

/// Raisons d'une note donnée par le chargeur au transporteur.
const shipperRatingReasons = ['PUNCTUAL', 'CAREFUL', 'FRIENDLY', 'GOOD_COMMUNICATION'];

/// Raisons d'une note donnée par le transporteur au chargeur.
const driverRatingReasons = ['GOODS_READY', 'QUICK_PAYMENT', 'GOOD_WELCOME', 'ACCURATE_INFO', 'FRIENDLY', 'GOOD_COMMUNICATION'];

class CategoryRef {
  const CategoryRef(this.id, this.code, this.nameKey);
  final String id;

  /// TRICYCLE, VAN, TRUCK_10T, SEMI_TRAILER.
  final String code;
  final String nameKey;

  factory CategoryRef.fromJson(Json j) => CategoryRef('${j['id'] ?? ''}', '${j['code'] ?? ''}', '${j['nameKey'] ?? ''}');
}

/// Lieu de chargement ou de livraison. [contactName] et [contactPhone] : au chargement seulement.
class MissionPlace {
  const MissionPlace({required this.address, this.details, required this.location, this.contactName, this.contactPhone});
  final String address;
  final String? details;
  final LatLng location;
  final String? contactName;
  final String? contactPhone;

  factory MissionPlace.fromJson(Json j) => MissionPlace(
        address: '${j['address'] ?? ''}',
        details: j['details'] as String?,
        location: LatLng.maybe(j['location']) ?? const LatLng(0, 0),
        contactName: j['contactName'] as String?,
        contactPhone: j['contactPhone'] as String?,
      );
}

class MissionGoods {
  const MissionGoods({
    required this.categoryId,
    this.categoryCode,
    this.description,
    required this.byWeight,
    this.weightKg,
    this.volumeM3,
    required this.packagesCount,
    required this.isFragile,
    required this.isPerishable,
    required this.isRefrigerated,
  });
  final String categoryId;

  /// FOOD, MATERIALS… (offres et vue transporteur).
  final String? categoryCode;
  final String? description;
  final bool byWeight;
  final int? weightKg;
  final double? volumeM3;
  final int packagesCount;
  final bool isFragile;
  final bool isPerishable;
  final bool isRefrigerated;

  factory MissionGoods.fromJson(Json j) {
    final category = asJsonOrNull(j['category']);
    return MissionGoods(
      categoryId: '${j['categoryId'] ?? category?['id'] ?? ''}',
      categoryCode: (j['categoryCode'] ?? category?['code']) as String?,
      description: j['description'] as String?,
      byWeight: j['loadMeasure'] != 'VOLUME',
      weightKg: asIntOrNull(j['weightKg']),
      volumeM3: asDoubleOrNull(j['volumeM3']),
      packagesCount: asInt(j['packagesCount']),
      isFragile: j['isFragile'] == true,
      isPerishable: j['isPerishable'] == true,
      isRefrigerated: j['isRefrigerated'] == true,
    );
  }
}

class MissionOptions {
  const MissionOptions({required this.loading, required this.unloading, required this.floorsCount, required this.isUrgent});
  final bool loading;
  final bool unloading;
  final int floorsCount;
  final bool isUrgent;

  factory MissionOptions.fromJson(Json j) =>
      MissionOptions(loading: j['loading'] == true, unloading: j['unloading'] == true, floorsCount: asInt(j['floorsCount']), isUrgent: j['isUrgent'] == true);
}

/// Montants en FCFA, frais de paiement non compris (ils s'ajoutent, à la charge du chargeur).
class MissionAmounts {
  const MissionAmounts({
    required this.price,
    required this.priceMin,
    required this.priceMax,
    required this.discountAmount,
    required this.adjustmentsAmount,
    required this.totalAmount,
    required this.depositRate,
    required this.depositAmount,
    this.depositStatus,
    this.balanceAmount,
    required this.outstandingAmount,
  });
  final int price;
  final int priceMin;
  final int priceMax;
  final int discountAmount;
  final int adjustmentsAmount;

  /// price − discount + ajustements.
  final int totalAmount;
  final double depositRate;
  final int depositAmount;

  /// Statut du paiement de l'acompte (PENDING, SUCCEEDED…), nul avant toute tentative.
  final String? depositStatus;

  /// Calculé à l'arrivée à destination.
  final int? balanceAmount;

  /// Reste dû après une réclamation : bloque toute nouvelle commande tant qu'il est > 0.
  final int outstandingAmount;

  factory MissionAmounts.fromJson(Json j) => MissionAmounts(
        price: asInt(j['price']),
        priceMin: asInt(j['priceMin']),
        priceMax: asInt(j['priceMax']),
        discountAmount: asInt(j['discountAmount']),
        adjustmentsAmount: asInt(j['adjustmentsAmount']),
        totalAmount: asInt(j['totalAmount']),
        depositRate: asDoubleOrNull(j['depositRate']) ?? 0.5,
        depositAmount: asInt(j['depositAmount']),
        depositStatus: j['depositStatus'] as String?,
        balanceAmount: asIntOrNull(j['balanceAmount']),
        outstandingAmount: asInt(j['outstandingAmount']),
      );
}

/// Transporteur engagé sur la course (vu par le chargeur).
class MissionDriver {
  const MissionDriver({required this.id, required this.firstName, required this.lastName, this.phone, this.photoUrl, this.ratingAvg, required this.ratingCount});
  final String id;
  final String firstName;
  final String lastName;
  final String? phone;
  final String? photoUrl;
  final double? ratingAvg;
  final int ratingCount;

  String get name => '$firstName $lastName'.trim();

  factory MissionDriver.fromJson(Json j) => MissionDriver(
        id: '${j['id']}',
        firstName: '${j['firstName'] ?? ''}',
        lastName: '${j['lastName'] ?? ''}',
        phone: j['phone'] as String?,
        photoUrl: j['photoUrl'] as String?,
        ratingAvg: asDoubleOrNull(j['ratingAvg']),
        ratingCount: asInt(j['ratingCount']),
      );
}

class MissionVehicle {
  const MissionVehicle(this.id, this.plateNumber, this.category);
  final String id;
  final String plateNumber;
  final CategoryRef? category;

  factory MissionVehicle.fromJson(Json j) =>
      MissionVehicle('${j['id']}', '${j['plateNumber'] ?? ''}', j['category'] is Map ? CategoryRef.fromJson(j['category'] as Json) : null);
}

class MissionPhotoDto {
  const MissionPhotoDto(this.id, this.kind, this.url, this.createdAt);
  final String id;
  final PhotoKind kind;

  /// Lien signé, valable 5 minutes.
  final String url;
  final DateTime createdAt;

  factory MissionPhotoDto.fromJson(Json j) => MissionPhotoDto('${j['id']}', PhotoKind.parse(j['kind']), '${j['url'] ?? ''}', asDateOr(j['createdAt']));
}

/// Heures des étapes de la course.
class MissionTimeline {
  const MissionTimeline(this.raw);
  final Json raw;

  DateTime? get publishedAt => asDate(raw['publishedAt']);
  DateTime? get searchExpiresAt => asDate(raw['searchExpiresAt']);
  DateTime? get acceptedAt => asDate(raw['acceptedAt']);
  DateTime? get departedToPickupAt => asDate(raw['departedToPickupAt']);
  DateTime? get arrivedPickupAt => asDate(raw['arrivedPickupAt']);
  DateTime? get departedAt => asDate(raw['departedAt']);
  DateTime? get arrivedDestinationAt => asDate(raw['arrivedDestinationAt']);
  DateTime? get balancePaidAt => asDate(raw['balancePaidAt']);
  DateTime? get deliveredAt => asDate(raw['deliveredAt']);
  DateTime? get closedAt => asDate(raw['closedAt']);
}

class MissionCancellation {
  const MissionCancellation({required this.at, this.by, this.reason, this.note, this.retainedAmount});
  final DateTime at;

  /// SHIPPER, CARRIER, DRIVER, ADMIN, SYSTEM.
  final String? by;
  final String? reason;
  final String? note;
  final int? retainedAmount;

  factory MissionCancellation.fromJson(Json j) =>
      MissionCancellation(at: asDateOr(j['at']), by: j['by'] as String?, reason: j['reason'] as String?, note: j['note'] as String?, retainedAmount: asIntOrNull(j['retainedAmount']));
}

/// Frais imprévus déclarés par le transporteur au chargement (surpoids, attente…).
class AdjustmentDto {
  const AdjustmentDto({
    required this.id,
    required this.missionId,
    required this.type,
    required this.amount,
    required this.note,
    required this.status,
    this.shipperRefusalNote,
    this.arbitrationNote,
    this.decidedAt,
    this.photos = const [],
    required this.createdAt,
  });
  final String id;
  final String missionId;
  final AdjustmentType type;
  final int amount;
  final String note;
  final AdjustmentStatus status;
  final String? shipperRefusalNote;
  final String? arbitrationNote;
  final DateTime? decidedAt;
  final List<MissionPhotoDto> photos;
  final DateTime createdAt;

  factory AdjustmentDto.fromJson(Json j) => AdjustmentDto(
        id: '${j['id']}',
        missionId: '${j['missionId'] ?? ''}',
        type: AdjustmentType.parse(j['type']),
        amount: asInt(j['amount']),
        note: '${j['note'] ?? ''}',
        status: AdjustmentStatus.parse(j['status']),
        shipperRefusalNote: j['shipperRefusalNote'] as String?,
        arbitrationNote: j['arbitrationNote'] as String?,
        decidedAt: asDate(j['decidedAt']),
        photos: asList(j['photos'], MissionPhotoDto.fromJson),
        createdAt: asDateOr(j['createdAt']),
      );
}

/// Course dans la liste du chargeur.
class MissionSummaryDto {
  const MissionSummaryDto({
    required this.id,
    required this.reference,
    required this.status,
    this.scheduledAt,
    required this.pickupAddress,
    required this.dropoffAddress,
    required this.vehicleCategory,
    required this.totalAmount,
    required this.depositAmount,
    required this.outstandingAmount,
    required this.createdAt,
  });
  final String id;
  final String reference;
  final MissionStatus status;
  final DateTime? scheduledAt;
  final String pickupAddress;
  final String dropoffAddress;
  final CategoryRef vehicleCategory;
  final int totalAmount;
  final int depositAmount;
  final int outstandingAmount;
  final DateTime createdAt;

  factory MissionSummaryDto.fromJson(Json j) => MissionSummaryDto(
        id: '${j['id']}',
        reference: '${j['reference'] ?? ''}',
        status: MissionStatus.parse(j['status']),
        scheduledAt: asDate(j['scheduledAt']),
        pickupAddress: '${j['pickupAddress'] ?? ''}',
        dropoffAddress: '${j['dropoffAddress'] ?? ''}',
        vehicleCategory: CategoryRef.fromJson(asJson(j['vehicleCategory'])),
        totalAmount: asInt(j['totalAmount']),
        depositAmount: asInt(j['depositAmount']),
        outstandingAmount: asInt(j['outstandingAmount']),
        createdAt: asDateOr(j['createdAt']),
      );
}

/// Course complète vue par le chargeur (`GET /missions/:id`).
class MissionDto {
  const MissionDto({
    required this.id,
    required this.reference,
    required this.status,
    this.scheduledAt,
    required this.pickup,
    required this.dropoff,
    required this.recipientName,
    required this.recipientPhone,
    required this.goods,
    required this.options,
    required this.vehicleCategory,
    required this.distanceM,
    required this.durationS,
    this.routePolyline,
    required this.amounts,
    this.deliveryCode,
    this.driver,
    this.vehicle,
    this.photos = const [],
    this.adjustments = const [],
    required this.timeline,
    this.cancellation,
    required this.createdAt,
  });
  final String id;

  /// Référence affichée : MI-261130-4F7K.
  final String reference;
  final MissionStatus status;
  final DateTime? scheduledAt;
  final MissionPlace pickup;
  final MissionPlace dropoff;
  final String recipientName;
  final String recipientPhone;
  final MissionGoods goods;
  final MissionOptions options;
  final CategoryRef vehicleCategory;
  final int distanceM;
  final int durationS;

  /// Tracé encodé (polyline Google), nul si le calcul d'itinéraire a échoué.
  final String? routePolyline;
  final MissionAmounts amounts;

  /// Code à quatre chiffres à donner au destinataire : de IN_TRANSIT au paiement du solde.
  final String? deliveryCode;
  final MissionDriver? driver;
  final MissionVehicle? vehicle;
  final List<MissionPhotoDto> photos;
  final List<AdjustmentDto> adjustments;
  final MissionTimeline timeline;
  final MissionCancellation? cancellation;
  final DateTime createdAt;

  factory MissionDto.fromJson(Json j) {
    final recipient = asJson(j['recipient']);
    return MissionDto(
      id: '${j['id']}',
      reference: '${j['reference'] ?? ''}',
      status: MissionStatus.parse(j['status']),
      scheduledAt: asDate(j['scheduledAt']),
      pickup: MissionPlace.fromJson(asJson(j['pickup'])),
      dropoff: MissionPlace.fromJson(asJson(j['dropoff'])),
      recipientName: '${recipient['name'] ?? ''}',
      recipientPhone: '${recipient['phone'] ?? ''}',
      goods: MissionGoods.fromJson(asJson(j['goods'])),
      options: MissionOptions.fromJson(asJson(j['options'])),
      vehicleCategory: CategoryRef.fromJson(asJson(j['vehicleCategory'])),
      distanceM: asInt(j['distanceM']),
      durationS: asInt(j['durationS']),
      routePolyline: j['routePolyline'] as String?,
      amounts: MissionAmounts.fromJson(asJson(j['amounts'])),
      deliveryCode: j['deliveryCode'] as String?,
      driver: j['driver'] is Map ? MissionDriver.fromJson(j['driver'] as Json) : null,
      vehicle: j['vehicle'] is Map ? MissionVehicle.fromJson(j['vehicle'] as Json) : null,
      photos: asList(j['photos'], MissionPhotoDto.fromJson),
      adjustments: asList(j['adjustments'], AdjustmentDto.fromJson),
      timeline: MissionTimeline(asJson(j['timeline'])),
      cancellation: j['cancellation'] is Map ? MissionCancellation.fromJson(j['cancellation'] as Json) : null,
      createdAt: asDateOr(j['createdAt']),
    );
  }
}

/// Ce que coûterait une annulation maintenant (`GET /missions/:id/cancellation-preview`).
class CancellationPreviewDto {
  const CancellationPreviewDto({required this.status, required this.cancellable, required this.free, required this.depositPaid, required this.retainedAmount, required this.refundAmount});
  final MissionStatus status;
  final bool cancellable;
  final bool free;
  final int depositPaid;
  final int retainedAmount;

  /// Remboursé au chargeur, frais de paiement non compris.
  final int refundAmount;

  factory CancellationPreviewDto.fromJson(Json j) => CancellationPreviewDto(
        status: MissionStatus.parse(j['status']),
        cancellable: j['cancellable'] == true,
        free: j['free'] == true,
        depositPaid: asInt(j['depositPaid']),
        retainedAmount: asInt(j['retainedAmount']),
        refundAmount: asInt(j['refundAmount']),
      );
}

/// Lien du reçu PDF, valable 5 minutes.
class ReceiptDto {
  const ReceiptDto(this.kind, this.url, this.expiresAt);

  /// DEPOSIT ou BALANCE.
  final String kind;
  final String url;
  final DateTime? expiresAt;

  factory ReceiptDto.fromJson(Json j) => ReceiptDto('${j['kind']}', '${j['url']}', asDate(j['expiresAt']));
}

/// Note donnée après la livraison. [reasons] : [shipperRatingReasons] ou [driverRatingReasons].
class RatingRequest {
  const RatingRequest(this.score, {this.reasons = const [], this.comment});
  final int score;
  final List<String> reasons;
  final String? comment;

  Json toJson() => {
        'score': score,
        if (reasons.isNotEmpty) 'reasons': reasons,
        if (comment != null && comment!.trim().isNotEmpty) 'comment': comment!.trim(),
      };
}

class RatingDto {
  const RatingDto(this.id, this.missionId, this.direction, this.score, this.reasons, this.comment);
  final String id;
  final String missionId;

  /// SHIPPER_TO_DRIVER ou DRIVER_TO_SHIPPER.
  final String direction;
  final int score;
  final List<String> reasons;
  final String? comment;

  factory RatingDto.fromJson(Json j) =>
      RatingDto('${j['id']}', '${j['missionId'] ?? ''}', '${j['direction'] ?? ''}', asInt(j['score']), asStrings(j['reasons']), j['comment'] as String?);
}

/// Mission dont le chargeur doit encore un montant (détail de l'erreur 409 OUTSTANDING_BALANCE).
class OwedMission {
  const OwedMission(this.id, this.reference, this.outstandingAmount);
  final String id;
  final String reference;
  final int outstandingAmount;

  factory OwedMission.fromJson(Json j) => OwedMission('${j['id']}', '${j['reference'] ?? ''}', asInt(j['outstandingAmount']));

  /// Lit `details` d'une erreur OUTSTANDING_BALANCE : total et missions concernées.
  static (int total, List<OwedMission> missions) fromDetails(Object? details) {
    final d = asJson(details);
    return (asInt(d['totalAmount']), asList(d['missions'], OwedMission.fromJson));
  }
}
