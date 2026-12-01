// Gains et retraits du transporteur (lot 9) : solde, relevé, demandes de versement.

import 'common.dart';

enum PayoutStatus implements WireEnum {
  requested('REQUESTED'),
  approved('APPROVED'),
  processing('PROCESSING'),
  paid('PAID'),
  failed('FAILED'),
  rejected('REJECTED'),
  cancelled('CANCELLED'),
  unknown('');

  const PayoutStatus(this.wire);
  @override
  final String wire;
  static PayoutStatus parse(Object? raw) => parseWire(values, raw, unknown);

  /// Annulable par le transporteur.
  bool get cancellable => this == requested;
}

class EarningsPeriod {
  const EarningsPeriod(this.period, this.amount, this.missionsCount);

  /// Jour (2026-12-01), semaine ou mois selon `groupBy`.
  final String period;
  final int amount;
  final int missionsCount;

  factory EarningsPeriod.fromJson(Json j) => EarningsPeriod('${j['period']}', asInt(j['amount']), asInt(j['missionsCount']));
}

class EarningsDto {
  const EarningsDto({required this.from, required this.to, required this.groupBy, required this.total, required this.missionsCount, this.byPeriod = const []});
  final DateTime? from;
  final DateTime? to;

  /// day, week ou month.
  final String groupBy;
  final int total;
  final int missionsCount;
  final List<EarningsPeriod> byPeriod;

  factory EarningsDto.fromJson(Json j) => EarningsDto(
        from: asDate(j['from']),
        to: asDate(j['to']),
        groupBy: '${j['groupBy'] ?? 'day'}',
        total: asInt(j['total']),
        missionsCount: asInt(j['missionsCount']),
        byPeriod: asList(j['byPeriod'], EarningsPeriod.fromJson),
      );
}

/// `GET /carrier/balance` : solde retirable, retraits en cours, minimum de retrait, gains de la période.
class CarrierBalanceDto {
  const CarrierBalanceDto(this.balance, this.pendingPayoutsAmount, this.minPayoutAmount, this.earnings);
  final int balance;
  final int pendingPayoutsAmount;
  final int minPayoutAmount;
  final EarningsDto earnings;

  factory CarrierBalanceDto.fromJson(Json j) =>
      CarrierBalanceDto(asInt(j['balance']), asInt(j['pendingPayoutsAmount']), asInt(j['minPayoutAmount'], 1000), EarningsDto.fromJson(asJson(j['earnings'])));
}

/// Ligne du relevé. [amount] est signé (crédit > 0, débit < 0).
class LedgerEntryDto {
  const LedgerEntryDto({required this.id, required this.type, required this.amount, required this.balanceAfter, this.missionId, this.missionReference, this.payoutId, this.payoutReference, this.note, required this.createdAt});
  final String id;

  /// MISSION_EARNING, CANCELLATION_COMPENSATION, PAYOUT, PAYOUT_REVERSAL, ADMIN_CREDIT, ADMIN_DEBIT,
  /// DISPUTE_ADJUSTMENT, OUTSTANDING_EARNING, GESTURE_DEBIT.
  final String type;
  final int amount;
  final int balanceAfter;
  final String? missionId;
  final String? missionReference;
  final String? payoutId;
  final String? payoutReference;
  final String? note;
  final DateTime createdAt;

  factory LedgerEntryDto.fromJson(Json j) => LedgerEntryDto(
        id: '${j['id']}',
        type: '${j['type'] ?? ''}',
        amount: asInt(j['amount']),
        balanceAfter: asInt(j['balanceAfter']),
        missionId: j['missionId'] as String?,
        missionReference: j['missionReference'] as String?,
        payoutId: j['payoutId'] as String?,
        payoutReference: j['payoutReference'] as String?,
        note: j['note'] as String?,
        createdAt: asDateOr(j['createdAt']),
      );
}

/// Demande de versement, payée à la main par l'équipe Finance sur le compte PAYOUT.
class PayoutDto {
  const PayoutDto({required this.id, required this.reference, required this.amount, required this.fee, required this.status, required this.operator, required this.payoutPhone, this.rejectionReason, this.failureReason, this.paidAt, required this.createdAt});
  final String id;

  /// PO-…
  final String reference;
  final int amount;
  final int fee;
  final PayoutStatus status;
  final String operator;
  final String payoutPhone;
  final String? rejectionReason;
  final String? failureReason;
  final DateTime? paidAt;
  final DateTime createdAt;

  factory PayoutDto.fromJson(Json j) => PayoutDto(
        id: '${j['id']}',
        reference: '${j['reference'] ?? ''}',
        amount: asInt(j['amount']),
        fee: asInt(j['fee']),
        status: PayoutStatus.parse(j['status']),
        operator: '${j['operator'] ?? ''}',
        payoutPhone: '${j['payoutPhone'] ?? ''}',
        rejectionReason: j['rejectionReason'] as String?,
        failureReason: j['failureReason'] as String?,
        paidAt: asDate(j['paidAt']),
        createdAt: asDateOr(j['createdAt']),
      );
}
