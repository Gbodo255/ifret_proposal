// Catalogue et devis (lot 3).

import 'common.dart';

/// Catégorie de véhicule du catalogue (TRICYCLE, VAN, TRUCK_10T, SEMI_TRAILER).
class VehicleCategoryDto {
  const VehicleCategoryDto(this.id, this.code, this.maxPayloadKg, {this.maxVolumeM3, this.requiresAnatt = false});
  final String id;
  final String code;
  final int maxPayloadKg;
  final double? maxVolumeM3;

  /// Le véhicule doit avoir l'autorisation de l'ANaTT (gros porteurs).
  final bool requiresAnatt;

  factory VehicleCategoryDto.fromJson(Json j) =>
      VehicleCategoryDto(j['id'] as String, j['code'] as String, (j['maxPayloadKg'] as num).toInt(),
          maxVolumeM3: (j['maxVolumeM3'] as num?)?.toDouble(), requiresAnatt: j['requiresAnatt'] as bool? ?? false);
}

/// Catégorie de marchandise (FOOD, MATERIALS…). `allowed` est faux pour une marchandise interdite.
class GoodsCategoryDto {
  const GoodsCategoryDto(this.id, this.code, this.allowed);
  final String id;
  final String code;
  final bool allowed;

  factory GoodsCategoryDto.fromJson(Json j) => GoodsCategoryDto(j['id'] as String, j['code'] as String, j['status'] == 'ALLOWED');
}

/// Réglages de l'app (`GET /config`) dont le mobile se sert : opérateurs actifs et taux des frais de paiement.
class AppConfigDto {
  const AppConfigDto({required this.enabledOperators, required this.paymentFeeRate, this.maxScheduleDays, this.supportPhone});

  /// Clés de `mobileMoney` (mtn, moov, celtiis), dans l'ordre du serveur.
  final List<String> enabledOperators;

  /// Taux des frais de paiement que le serveur ajoute au montant (0,015) ; 0 s'il n'en ajoute pas.
  final double paymentFeeRate;
  final int? maxScheduleDays;

  /// Numéro de l'assistance ILT (format international), s'il est configuré.
  final String? supportPhone;

  factory AppConfigDto.fromJson(Json j) => AppConfigDto(
        enabledOperators: [for (final o in (j['enabledOperators'] as List?) ?? const []) '$o'.toLowerCase()],
        paymentFeeRate: asDoubleOrNull(j['paymentFeeRate']) ?? 0,
        maxScheduleDays: (j['maxScheduleDays'] as num?)?.toInt(),
        supportPhone: switch (j['supportPhone']) { final String p when p.trim().isNotEmpty => p.trim(), _ => null },
      );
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
