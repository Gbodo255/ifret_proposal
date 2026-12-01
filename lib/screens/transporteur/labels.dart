import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/dto.dart';
import '../../routes.dart';
import '../../widgets/ui.dart';

// Textes du transporteur pour les codes du serveur, et petits éléments partagés par ses écrans.

/// Pourquoi le transporteur ne peut pas passer en ligne (`eligibility.reasons`).
String eligibilityReason(String code) => switch (code) {
      'ACCOUNT_SUSPENDED' => 'Ton compte est suspendu.',
      'CARRIER_NOT_ACTIVE' => 'Ton dossier n’est pas encore validé par ILT.',
      'DRIVER_NOT_ACTIVE' => 'Ton profil de conducteur n’est pas actif.',
      'DRIVER_SUSPENDED' => 'Ton profil de conducteur est suspendu.',
      'DRIVER_DOCUMENTS_EXPIRED' => 'Ton permis ou une pièce d’identité a expiré.',
      'NO_VEHICLE' => 'Aucun véhicule validé ne t’est attribué.',
      'VEHICLE_NOT_ACTIVE' => 'Ton véhicule n’est pas encore validé.',
      'VEHICLE_DOCUMENTS_EXPIRED' => 'Un document du véhicule a expiré (assurance, visite technique…).',
      _ => 'Ton dossier doit être mis à jour ($code).',
    };

/// Motifs d'annulation proposés au transporteur ([driverCancelReasons]).
String driverCancelLabel(String code) => switch (code) {
      'DRIVER_UNAVAILABLE' => 'Je ne suis plus disponible',
      'VEHICLE_ISSUE' => 'Problème avec le véhicule',
      'NON_COMPLIANT_GOODS' => 'Marchandise non conforme',
      'WAIT_TOO_LONG' => 'Attente trop longue au chargement',
      _ => 'Autre raison',
    };

/// Raisons d'une note donnée au chargeur ([driverRatingReasons]).
String driverRatingLabel(String code) => switch (code) {
      'GOODS_READY' => 'Marchandise prête',
      'QUICK_PAYMENT' => 'Paiement rapide',
      'GOOD_WELCOME' => 'Bon accueil',
      'ACCURATE_INFO' => 'Infos exactes',
      'FRIENDLY' => 'Aimable',
      'GOOD_COMMUNICATION' => 'Bonne communication',
      _ => code,
    };

String driverAdjustmentLabel(AdjustmentType t) => switch (t) {
      AdjustmentType.overweight => 'Surpoids',
      AdjustmentType.waiting => 'Attente',
      AdjustmentType.extraPackages => 'Colis en plus',
      _ => 'Autre',
    };

(String, Tone) driverAdjustmentState(AdjustmentStatus s) => switch (s) {
      AdjustmentStatus.pendingShipper => ('En attente du chargeur', Tone.warning),
      AdjustmentStatus.pendingArbitration => ('Arbitrage ILT', Tone.warning),
      AdjustmentStatus.acceptedByShipper => ('Accepté', Tone.success),
      AdjustmentStatus.approvedByAdmin => ('Validé par ILT', Tone.success),
      AdjustmentStatus.rejectedByAdmin => ('Refusé par ILT', Tone.neutral),
      AdjustmentStatus.withdrawn => ('Retiré', Tone.neutral),
      _ => ('Inconnu', Tone.neutral),
    };

(String, Tone) payoutState(PayoutStatus s) => switch (s) {
      PayoutStatus.requested => ('Demandé', Tone.primary),
      PayoutStatus.approved || PayoutStatus.processing => ('En cours', Tone.primary),
      PayoutStatus.paid => ('Versé', Tone.success),
      PayoutStatus.failed => ('Échoué', Tone.warning),
      PayoutStatus.rejected => ('Refusé', Tone.warning),
      PayoutStatus.cancelled => ('Annulé', Tone.neutral),
      _ => ('Inconnu', Tone.neutral),
    };

String ledgerLabel(String type) => switch (type) {
      'MISSION_EARNING' => 'Mission livrée',
      'CANCELLATION_COMPENSATION' => 'Dédommagement d’annulation',
      'PAYOUT' => 'Retrait',
      'PAYOUT_REVERSAL' => 'Retrait annulé',
      'ADMIN_CREDIT' => 'Crédit ILT',
      'ADMIN_DEBIT' => 'Débit ILT',
      'DISPUTE_ADJUSTMENT' => 'Réclamation',
      'OUTSTANDING_EARNING' => 'Montant dû réglé',
      'GESTURE_DEBIT' => 'Geste commercial',
      _ => type,
    };

String withdrawnLabel(String reason) => switch (reason) {
      'TAKEN' => 'Un autre transporteur a pris cette mission.',
      'CANCELLED' => 'Le chargeur a annulé sa demande.',
      'EXPIRED' => 'Le temps pour répondre est écoulé.',
      _ => 'Cette offre n’est plus disponible.',
    };

/// Étiquette courte de l'étape d'une mission.
String missionStage(MissionStatus s) => switch (s) {
      MissionStatus.accepted => 'Programmée',
      MissionStatus.toPickup => 'Vers le chargement',
      MissionStatus.atPickup => 'Chargement',
      MissionStatus.inTransit => 'En route',
      MissionStatus.atDestination => 'En attente du solde',
      MissionStatus.balancePaid => 'À livrer',
      MissionStatus.delivered || MissionStatus.closed => 'Livrée',
      MissionStatus.disputed => 'Réclamation',
      MissionStatus.cancelled => 'Annulée',
      MissionStatus.expired => 'Expirée',
      _ => 'Recherche',
    };

/// Avancement de la mission, pour la barre de la carte.
double missionProgress(MissionStatus s) => switch (s) {
      MissionStatus.accepted => 0,
      MissionStatus.toPickup => .05,
      MissionStatus.atPickup => .1,
      MissionStatus.inTransit => .5,
      _ => 1,
    };

/// Écran de l'étape en cours d'une mission du serveur.
String liveMissionRoute(MissionStatus s) => switch (s) {
      MissionStatus.accepted => R.tMission,
      MissionStatus.toPickup || MissionStatus.atPickup => R.tChargement,
      MissionStatus.inTransit || MissionStatus.atDestination => R.tArrivee,
      MissionStatus.balancePaid => R.tLivraison,
      MissionStatus.delivered => R.tNotation,
      _ => R.t,
    };

const _days = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
const _months = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];

String hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// « aujourd’hui, 09:00 », « demain, 14:30 », « 3 déc., 08:00 » ; nul : course immédiate.
String whenLabel(DateTime? d) {
  if (d == null) return 'dès que possible';
  final today = DateUtils.dateOnly(DateTime.now());
  final day = DateUtils.dateOnly(d);
  final diff = day.difference(today).inDays;
  final label = switch (diff) { 0 => 'aujourd’hui', 1 => 'demain', -1 => 'hier', _ => '${d.day} ${_months[d.month - 1]}' };
  return '$label, ${hhmm(d)}';
}

/// « 1 déc. ».
String shortDate(DateTime d) => '${d.day} ${_months[d.month - 1]}';

/// Initiale du jour de la semaine (L, M, M, J…), et nom complet.
String weekdayInitial(DateTime d) => _days[d.weekday - 1][0].toUpperCase();
String weekdayName(DateTime d) => _days[d.weekday - 1];
String monthShort(int month) => _months[month - 1];

/// « 415 km » ; « 800 m » sous le kilomètre.
String distanceLabel(int metres) => metres < 1000 ? '$metres m' : '${(metres / 1000).round()} km';

/// « environ 7 h », « 45 min ».
String durationLabel(int seconds) {
  final minutes = (seconds / 60).round();
  return minutes < 60 ? '$minutes min' : 'environ ${minutes ~/ 60} h${minutes % 60 >= 30 ? ' 30' : ''}';
}

/// Charge d'une marchandise : « 6 t · 80 colis ».
String goodsLoad(MissionGoods g) {
  final load = g.byWeight
      ? (g.weightKg == null ? '' : (g.weightKg! >= 1000 ? '${(g.weightKg! / 1000).toStringAsFixed(g.weightKg! % 1000 == 0 ? 0 : 1).replaceAll('.', ',')} t' : '${g.weightKg} kg'))
      : (g.volumeM3 == null ? '' : '${g.volumeM3!.toStringAsFixed(g.volumeM3! % 1 == 0 ? 0 : 1).replaceAll('.', ',')} m³');
  return [if (load.isNotEmpty) load, '${g.packagesCount} colis'].join(' · ');
}

String goodsCategory(MissionGoods g) => switch (g.categoryCode) {
      'MATERIALS' => 'Matériaux',
      'FOOD' => 'Alimentaire',
      'TEXTILE' => 'Textile',
      'FURNITURE' => 'Mobilier',
      'ELECTRONICS' => 'Électronique',
      null => 'Marchandise',
      final code => code[0] + code.substring(1).toLowerCase().replaceAll('_', ' '),
    };

/// Compte à rebours jusqu'à [until] (fin d'une offre, d'un QR) ; [onDone] une fois écoulé.
class Countdown extends StatefulWidget {
  const Countdown(this.until, {super.key, this.prefix = 'Expire dans', this.onDone, this.shadow = false});
  final DateTime until;
  final String prefix;
  final VoidCallback? onDone;
  final bool shadow;

  @override
  State<Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<Countdown> {
  Timer? _timer;

  Duration get _left {
    final d = widget.until.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  @override
  void initState() {
    super.initState();
    _start();
  }

  /// Nouvelle échéance (QR renouvelé) : le minuteur, arrêté à la précédente, repart.
  @override
  void didUpdateWidget(Countdown old) {
    super.didUpdateWidget(old);
    if (old.until != widget.until) _start();
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      if (_left == Duration.zero) {
        _timer?.cancel();
        widget.onDone?.call();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = _left;
    if (left == Duration.zero) return Tag('Expirée', tone: Tone.neutral, icon: LucideIcons.timerOff, shadow: widget.shadow);
    final text = '${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}';
    return Tag('${widget.prefix} $text', tone: Tone.warning, icon: LucideIcons.timer, shadow: widget.shadow);
  }
}
