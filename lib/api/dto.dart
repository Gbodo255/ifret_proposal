// Objets rendus par le serveur (voir docs/api/openapi.json). On ne garde que les champs lus par l'app.

typedef Json = Map<String, dynamic>;

/// Compte connecté (`MeDto`).
class MeDto {
  const MeDto({
    required this.id,
    required this.phone,
    required this.firstName,
    required this.lastName,
    this.email,
    this.companyName,
    required this.profiles,
    this.carrierStatus,
    this.teamCode,
  });

  final String id;

  /// Format international : +2290197000012.
  final String phone;
  final String firstName;
  final String lastName;
  final String? email;
  final String? companyName;

  /// SHIPPER, CARRIER, DRIVER.
  final List<String> profiles;

  /// DRAFT, PENDING_VERIFICATION, CHANGES_REQUESTED, ACTIVE, REJECTED, SUSPENDED.
  final String? carrierStatus;
  final String? teamCode;

  bool get isCarrier => profiles.contains('CARRIER');
  bool get isShipper => profiles.contains('SHIPPER');

  factory MeDto.fromJson(Json j) {
    final carrier = j['carrier'] as Json?;
    return MeDto(
      id: j['id'] as String,
      phone: j['phone'] as String,
      firstName: j['firstName'] as String,
      lastName: j['lastName'] as String,
      email: j['email'] as String?,
      companyName: j['companyName'] as String?,
      profiles: [for (final p in j['profiles'] as List) p as String],
      carrierStatus: carrier?['status'] as String?,
      teamCode: carrier?['teamCode'] as String?,
    );
  }
}

/// Réponse de `POST /auth/phone/verify`.
class PhoneVerification {
  const PhoneVerification(this.phone, this.accountExists, this.token);
  final String phone;
  final bool accountExists;
  final String token;

  factory PhoneVerification.fromJson(Json j) => PhoneVerification(j['phone'] as String, j['accountExists'] as bool, j['phoneVerificationToken'] as String);
}

class LatLng {
  const LatLng(this.lat, this.lng);
  final double lat;
  final double lng;

  factory LatLng.fromJson(Json j) => LatLng((j['lat'] as num).toDouble(), (j['lng'] as num).toDouble());
  Json toJson() => {'lat': lat, 'lng': lng};
}

class AddressDto {
  const AddressDto({required this.id, required this.label, required this.kind, required this.address, required this.location, this.contactName, required this.isDefault});
  final String id;
  final String label;

  /// PICKUP ou DROPOFF.
  final String kind;
  final String address;
  final LatLng location;
  final String? contactName;
  final bool isDefault;

  factory AddressDto.fromJson(Json j) => AddressDto(
        id: j['id'] as String,
        label: j['label'] as String,
        kind: j['kind'] as String,
        address: j['address'] as String,
        location: LatLng.fromJson(j['location'] as Json),
        contactName: j['contactName'] as String?,
        isDefault: j['isDefault'] as bool,
      );
}

class MoneyAccountDto {
  const MoneyAccountDto(this.id, this.purpose, this.operator, this.phone, this.isDefault);
  final String id;

  /// PAYMENT (chargeur) ou PAYOUT (transporteur).
  final String purpose;

  /// MTN, MOOV, CELTIIS.
  final String operator;
  final String phone;
  final bool isDefault;

  factory MoneyAccountDto.fromJson(Json j) => MoneyAccountDto(j['id'] as String, j['purpose'] as String, j['operator'] as String, j['phone'] as String, j['isDefault'] as bool);
}

class InboxItemDto {
  const InboxItemDto(this.id, this.event, this.title, this.body, this.read, this.createdAt);
  final String id;
  final String event;
  final String title;
  final String body;
  final bool read;
  final DateTime createdAt;

  factory InboxItemDto.fromJson(Json j) =>
      InboxItemDto(j['id'] as String, j['event'] as String, j['title'] as String, j['body'] as String, j['readAt'] != null, DateTime.parse(j['createdAt'] as String).toLocal());
}

/// Catégorie de véhicule du catalogue (TRICYCLE, VAN, TRUCK_10T, SEMI_TRAILER).
class VehicleCategoryDto {
  const VehicleCategoryDto(this.id, this.code, this.maxPayloadKg, {this.requiresAnatt = false});
  final String id;
  final String code;
  final int maxPayloadKg;

  /// Le véhicule doit avoir l'autorisation de l'ANaTT (gros porteurs).
  final bool requiresAnatt;

  factory VehicleCategoryDto.fromJson(Json j) =>
      VehicleCategoryDto(j['id'] as String, j['code'] as String, (j['maxPayloadKg'] as num).toInt(), requiresAnatt: j['requiresAnatt'] as bool? ?? false);
}

/// Catégorie de marchandise (FOOD, MATERIALS…). `allowed` est faux pour une marchandise interdite.
class GoodsCategoryDto {
  const GoodsCategoryDto(this.id, this.code, this.allowed);
  final String id;
  final String code;
  final bool allowed;

  factory GoodsCategoryDto.fromJson(Json j) => GoodsCategoryDto(j['id'] as String, j['code'] as String, j['status'] == 'ALLOWED');
}

/// Prix calculé par le serveur pour un trajet et une charge.
class QuoteDto {
  const QuoteDto({
    required this.id,
    required this.vehicleCode,
    this.suggestedCode,
    required this.distanceM,
    required this.durationS,
    required this.price,
    required this.priceMin,
    required this.priceMax,
    required this.discountAmount,
    required this.totalAmount,
    required this.depositAmount,
    required this.balanceAmount,
    this.promoCode,
    required this.expiresAt,
  });

  final String id;
  final String vehicleCode;
  final String? suggestedCode;
  final int distanceM;
  final int durationS;
  final int price;
  final int priceMin;
  final int priceMax;
  final int discountAmount;
  final int totalAmount;
  final int depositAmount;
  final int balanceAmount;
  final String? promoCode;
  final DateTime expiresAt;

  factory QuoteDto.fromJson(Json j) => QuoteDto(
        id: j['id'] as String,
        vehicleCode: (j['vehicleCategory'] as Json)['code'] as String,
        suggestedCode: (j['suggestedCategory'] as Json?)?['code'] as String?,
        distanceM: (j['distanceM'] as num).toInt(),
        durationS: (j['durationS'] as num).toInt(),
        price: (j['price'] as num).toInt(),
        priceMin: (j['priceMin'] as num).toInt(),
        priceMax: (j['priceMax'] as num).toInt(),
        discountAmount: (j['discountAmount'] as num).toInt(),
        totalAmount: (j['totalAmount'] as num).toInt(),
        depositAmount: (j['depositAmount'] as num).toInt(),
        balanceAmount: (j['balanceAmount'] as num).toInt(),
        promoCode: j['promoCode'] as String?,
        expiresAt: DateTime.parse(j['expiresAt'] as String),
      );
}

/// Dossier du transporteur (`CarrierProfileDto`).
class CarrierProfileDto {
  const CarrierProfileDto({required this.status, this.teamCode, this.payoutAccountId, this.verificationStatus, this.decisionReason, required this.verificationTargetHours});
  final String status;
  final String? teamCode;
  final String? payoutAccountId;

  /// PENDING, IN_REVIEW, APPROVED, CHANGES_REQUESTED, REJECTED.
  final String? verificationStatus;
  final String? decisionReason;
  final int verificationTargetHours;

  factory CarrierProfileDto.fromJson(Json j) {
    final latest = j['latestVerification'] as Json?;
    return CarrierProfileDto(
      status: j['status'] as String,
      teamCode: j['teamCode'] as String?,
      payoutAccountId: (j['payoutAccount'] as Json?)?['id'] as String?,
      verificationStatus: latest?['status'] as String?,
      decisionReason: latest?['decisionReason'] as String?,
      verificationTargetHours: (j['verificationTargetHours'] as num).toInt(),
    );
  }
}

class VehicleDto {
  const VehicleDto(this.id, this.categoryCode, this.plateNumber, this.payloadKg, this.status);
  final String id;
  final String categoryCode;
  final String plateNumber;
  final int payloadKg;
  final String status;

  factory VehicleDto.fromJson(Json j) =>
      VehicleDto(j['id'] as String, (j['category'] as Json)['code'] as String, j['plateNumber'] as String, (j['payloadKg'] as num).toInt(), j['status'] as String);
}

class DocumentDto {
  const DocumentDto(this.id, this.type, this.status, {this.rejectionReason, this.expiresAt});
  final String id;

  /// ID_CARD, DRIVING_LICENSE, SELFIE, VEHICLE_REGISTRATION, INSURANCE, TECHNICAL_INSPECTION, VEHICLE_PHOTO…
  final String type;

  /// PENDING, APPROVED, REJECTED, EXPIRED, REPLACED.
  final String status;
  final String? rejectionReason;
  final String? expiresAt;

  factory DocumentDto.fromJson(Json j) =>
      DocumentDto(j['id'] as String, j['type'] as String, j['status'] as String, rejectionReason: j['rejectionReason'] as String?, expiresAt: j['expiresAt'] as String?);
}

/// Lien signé pour déposer un fichier.
class UploadTicket {
  const UploadTicket(this.key, this.url, this.headers);
  final String key;
  final String url;
  final Map<String, String> headers;

  factory UploadTicket.fromJson(Json j) => UploadTicket(j['key'] as String, j['url'] as String, {
        for (final e in ((j['headers'] as Json?) ?? const {}).entries) e.key: '${e.value}',
      });
}
