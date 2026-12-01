// Paiements KKiaPay (lot 7) : acompte, solde, reste dû. Le serveur calcule le montant ; les frais
// KKiaPay s'ajoutent, à la charge du chargeur. Seul le serveur dit qu'un paiement a réussi.

import 'common.dart';

enum PaymentStatus implements WireEnum {
  pending('PENDING'),
  processing('PROCESSING'),
  succeeded('SUCCEEDED'),
  failed('FAILED'),
  expired('EXPIRED'),
  toReconcile('TO_RECONCILE'),
  unknown('');

  const PaymentStatus(this.wire);
  @override
  final String wire;
  static PaymentStatus parse(Object? raw) => parseWire(values, raw, unknown);

  /// Résultat définitif. TO_RECONCILE : l'équipe ILT vérifie à la main, le chargeur attend.
  bool get isFinal => this == succeeded || this == failed || this == expired;
}

enum PaymentPurpose implements WireEnum {
  deposit('DEPOSIT'),
  balance('BALANCE'),
  unknown('');

  const PaymentPurpose(this.wire);
  @override
  final String wire;
  static PaymentPurpose parse(Object? raw) => parseWire(values, raw, unknown);
}

/// Ce qu'il faut donner au widget KKiaPay : `publicKey`, `sandbox`, `amount`, `phone`,
/// et [reference] comme `partnerId` (le serveur retrouve ainsi la transaction).
class WidgetSession {
  const WidgetSession({required this.publicKey, required this.sandbox, required this.amount, required this.reference, required this.phone});
  final String publicKey;
  final bool sandbox;
  final int amount;
  final String reference;

  /// Numéro du payeur, au format du serveur (+2290197000012) ; le widget peut vouloir les chiffres seuls.
  final String phone;

  factory WidgetSession.fromJson(Json j) => WidgetSession(
        publicKey: '${j['publicKey'] ?? ''}',
        sandbox: j['sandbox'] == true,
        amount: asInt(j['amount']),
        reference: '${j['reference'] ?? ''}',
        phone: '${j['phone'] ?? ''}',
      );
}

class PaymentDto {
  const PaymentDto({
    required this.id,
    required this.reference,
    required this.missionId,
    required this.purpose,
    required this.amount,
    this.gatewayFee,
    required this.operator,
    required this.phone,
    required this.channel,
    required this.status,
    this.failureReason,
    this.expiresAt,
    this.confirmedAt,
    this.widget,
  });
  final String id;

  /// PAY-…
  final String reference;
  final String missionId;
  final PaymentPurpose purpose;

  /// Hors frais KKiaPay.
  final int amount;

  /// Frais KKiaPay payés par le chargeur, connus après confirmation.
  final int? gatewayFee;

  /// MTN, MOOV, CELTIIS.
  final String operator;
  final String phone;

  /// IN_APP ou QR_CODE.
  final String channel;
  final PaymentStatus status;
  final String? failureReason;
  final DateTime? expiresAt;
  final DateTime? confirmedAt;
  final WidgetSession? widget;

  factory PaymentDto.fromJson(Json j) => PaymentDto(
        id: '${j['id']}',
        reference: '${j['reference'] ?? ''}',
        missionId: '${j['missionId'] ?? ''}',
        purpose: PaymentPurpose.parse(j['purpose']),
        amount: asInt(j['amount']),
        gatewayFee: asIntOrNull(j['gatewayFee']),
        operator: '${j['operator'] ?? ''}',
        phone: '${j['phone'] ?? ''}',
        channel: '${j['channel'] ?? 'IN_APP'}',
        status: PaymentStatus.parse(j['status']),
        failureReason: j['failureReason'] as String?,
        expiresAt: asDate(j['expiresAt']),
        confirmedAt: asDate(j['confirmedAt']),
        widget: j['widget'] is Map ? WidgetSession.fromJson(j['widget'] as Json) : null,
      );
}
