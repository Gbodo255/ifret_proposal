// Dossier du transporteur (lot 2).

import 'common.dart';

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

/// Membre de l'équipe (`GET /carrier/drivers`) : le transporteur lui-même (`isOwner`) puis ses
/// éventuels chauffeurs. [id] : identifiant de la ligne de conduite.
class TeamDriverDto {
  const TeamDriverDto(this.id, this.isOwner, this.status, this.assignedVehicleId);
  final String id;
  final bool isOwner;

  /// PENDING, ACTIVE, SUSPENDED…
  final String status;

  /// Véhicule qu'il conduit ; nul tant qu'aucun ne lui est attribué (motif NO_VEHICLE).
  final String? assignedVehicleId;

  factory TeamDriverDto.fromJson(Json j) =>
      TeamDriverDto(j['id'] as String, j['isOwner'] == true, '${j['status'] ?? ''}', j['assignedVehicle'] is Map ? (j['assignedVehicle'] as Json)['id'] as String? : null);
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
