// Contenu des événements temps réel (Socket.IO, espace `/app`).
// Source : ifret_backend_v2/src/infrastructure/realtime/realtime-events.ts et les services qui émettent.

import 'common.dart';
import 'finance.dart';
import 'missions.dart';
import 'payments.dart';

/// `mission:status` : la course change d'étape.
class MissionStatusEvent {
  const MissionStatusEvent(this.missionId, this.reference, this.from, this.to, this.actorType, this.at);
  final String missionId;
  final String reference;
  final MissionStatus from;
  final MissionStatus to;

  /// SHIPPER, CARRIER, DRIVER, ADMIN, SYSTEM.
  final String actorType;
  final DateTime? at;

  factory MissionStatusEvent.fromJson(Json j) =>
      MissionStatusEvent('${j['missionId']}', '${j['reference'] ?? ''}', MissionStatus.parse(j['from']), MissionStatus.parse(j['to']), '${j['actorType'] ?? ''}', asDate(j['at']));
}

/// `mission:location` : position du camion, vue par le chargeur (toutes les 5 s au plus).
class MissionLocationEvent {
  const MissionLocationEvent({required this.missionId, required this.lat, required this.lng, this.heading, this.speedMps, this.recordedAt, this.target, this.distanceM, this.etaSeconds, this.etaAt});
  final String missionId;
  final double lat;
  final double lng;
  final double? heading;
  final double? speedMps;
  final DateTime? recordedAt;

  /// PICKUP puis DROPOFF : là où va le camion.
  final String? target;

  /// Distance routière et temps restants, heure d'arrivée estimée.
  final int? distanceM;
  final int? etaSeconds;
  final DateTime? etaAt;

  factory MissionLocationEvent.fromJson(Json j) => MissionLocationEvent(
        missionId: '${j['missionId']}',
        lat: asDoubleOrNull(j['lat']) ?? 0,
        lng: asDoubleOrNull(j['lng']) ?? 0,
        heading: asDoubleOrNull(j['heading']),
        speedMps: asDoubleOrNull(j['speedMps']),
        recordedAt: asDate(j['recordedAt']),
        target: j['target'] as String?,
        distanceM: asIntOrNull(j['distanceM']),
        etaSeconds: asIntOrNull(j['etaSeconds']),
        etaAt: asDate(j['etaAt']),
      );
}

/// `mission:adjustment` : un ajustement est déclaré, retiré, accepté, refusé, arbitré.
class MissionAdjustmentEvent {
  const MissionAdjustmentEvent({required this.missionId, required this.adjustmentId, required this.action, required this.status, required this.amount, required this.adjustmentsAmount, this.balanceAmount, this.at});
  final String missionId;
  final String adjustmentId;

  /// DECLARED, WITHDRAWN, ACCEPTED, REFUSED, ESCALATED, APPROVED, REJECTED.
  final String action;
  final AdjustmentStatus status;
  final int amount;
  final int adjustmentsAmount;
  final int? balanceAmount;
  final DateTime? at;

  factory MissionAdjustmentEvent.fromJson(Json j) => MissionAdjustmentEvent(
        missionId: '${j['missionId']}',
        adjustmentId: '${j['adjustmentId']}',
        action: '${j['action'] ?? ''}',
        status: AdjustmentStatus.parse(j['status']),
        amount: asInt(j['amount']),
        adjustmentsAmount: asInt(j['adjustmentsAmount']),
        balanceAmount: asIntOrNull(j['balanceAmount']),
        at: asDate(j['at']),
      );
}

/// `payment:status` : résultat d'un paiement, vu par le payeur. C'est lui qui fait foi, pas le widget.
class PaymentStatusEvent {
  const PaymentStatusEvent({required this.paymentId, required this.missionId, required this.reference, required this.purpose, required this.status, required this.amount, this.failureReason});
  final String paymentId;
  final String missionId;
  final String reference;
  final PaymentPurpose purpose;
  final PaymentStatus status;
  final int amount;
  final String? failureReason;

  factory PaymentStatusEvent.fromJson(Json j) => PaymentStatusEvent(
        paymentId: '${j['paymentId']}',
        missionId: '${j['missionId'] ?? ''}',
        reference: '${j['reference'] ?? ''}',
        purpose: PaymentPurpose.parse(j['purpose']),
        status: PaymentStatus.parse(j['status']),
        amount: asInt(j['amount']),
        failureReason: j['failureReason'] as String?,
      );
}

/// `dispatch:withdrawn` : une offre disparaît. [reason] : TAKEN, CANCELLED, EXPIRED, RELEASED.
class DispatchWithdrawnEvent {
  const DispatchWithdrawnEvent(this.missionId, this.dispatchId, this.reason);
  final String missionId;
  final String? dispatchId;
  final String reason;

  factory DispatchWithdrawnEvent.fromJson(Json j) => DispatchWithdrawnEvent('${j['missionId']}', j['dispatchId'] as String?, '${j['reason'] ?? ''}');
}

/// `carrier:balance` : nouveau solde du transporteur, avec le mouvement ou le versement qui l'a changé.
class CarrierBalanceEvent {
  const CarrierBalanceEvent(this.balance, {this.entryType, this.entryAmount, this.payoutId, this.payoutStatus});
  final int balance;
  final String? entryType;
  final int? entryAmount;
  final String? payoutId;
  final PayoutStatus? payoutStatus;

  factory CarrierBalanceEvent.fromJson(Json j) {
    final entry = asJsonOrNull(j['entry']);
    final payout = asJsonOrNull(j['payout']);
    return CarrierBalanceEvent(
      asInt(j['balance']),
      entryType: entry?['type'] as String?,
      entryAmount: asIntOrNull(entry?['amount']),
      payoutId: payout?['id'] as String?,
      payoutStatus: payout == null ? null : PayoutStatus.parse(payout['status']),
    );
  }
}

/// `chat:read` : l'autre partie a lu la conversation. [reader] : USER, SUPPORT…
class ChatReadEvent {
  const ChatReadEvent(this.conversationId, this.reader, this.readAt);
  final String conversationId;
  final String reader;
  final DateTime? readAt;

  factory ChatReadEvent.fromJson(Json j) => ChatReadEvent('${j['conversationId']}', '${j['reader'] ?? ''}', asDate(j['readAt']));
}
