// Compte, session, adresses, comptes Mobile Money, notifications (lots 0 et 1).

import 'common.dart';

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
  const InboxItemDto(this.id, this.event, this.title, this.body, this.read, this.createdAt, {this.missionId});
  final String id;

  /// Clé de l'événement (ex. `mission.accepted`, `payment.succeeded`) : choisit l'icône et l'écran.
  final String event;
  final String title;
  final String body;
  final bool read;
  final DateTime createdAt;

  /// Course ou mission concernée, s'il y en a une.
  final String? missionId;

  factory InboxItemDto.fromJson(Json j) => InboxItemDto(
        j['id'] as String,
        j['event'] as String,
        j['title'] as String,
        j['body'] as String,
        j['readAt'] != null,
        DateTime.parse(j['createdAt'] as String).toLocal(),
        missionId: j['missionId'] as String?,
      );
}
