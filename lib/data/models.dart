import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../api/dto.dart' show AvailableMissionDto, DriverMissionDto, DriverMissionSummaryDto, MissionPlace, MissionStatus, QuoteDto, RouteDto;

enum Role { chargeur, transporteur }

/// Chemin d'une photo sans fichier local : photo déjà sur le serveur (dossier du transporteur),
/// ou photo des tests automatiques, qui n'ont pas d'appareil photo.
const kPhotoWithoutFile = 'sans-fichier';

/// Les quatre catégories de véhicules illustrées dans la maquette.
enum Vehicle {
  tricycle('Tricycle', 'Tricycle', 'Petits colis, courtes distances', 'assets/images/vehicule_tricycle.jpg', 500, 'TRICYCLE'),
  van('Camionnette', 'Camionnette', 'Cartons, sacs · jusqu’à 1,5 t', 'assets/images/vehicule_camionnette.jpg', 1500, 'VAN'),
  truck('Camion', 'Camion 10 t bâché', 'Palettes, matériaux · jusqu’à 10 t', 'assets/images/vehicule_camion.jpg', 10000, 'TRUCK_10T'),
  semi('Semi', 'Semi-remorque', 'Gros volumes · jusqu’à 30 t', 'assets/images/vehicule_semi.jpg', 30000, 'SEMI_TRAILER');

  const Vehicle(this.short, this.name, this.capacity, this.asset, this.maxKg, this.code);

  /// Code de la catégorie dans le catalogue du serveur.
  final String code;
  static Vehicle? ofCode(String code) => values.where((v) => v.code == code).firstOrNull;
  final String short;
  final String name;
  final String capacity;
  final String asset;
  final int maxKg;

  /// Plus petit véhicule capable de porter ce poids.
  static Vehicle forWeight(int kg) => values.firstWhere((v) => kg <= v.maxKg, orElse: () => semi);
}

@immutable
class Place {
  const Place(this.name, this.detail, this.lat, this.lng);
  final String name;
  final String detail;
  final double lat;
  final double lng;

  /// Ville ou premier mot utile, pour les titres courts « Cotonou → Parakou ».
  String get city => detail.isEmpty ? name : detail.split(RegExp(r'[,·]')).last.trim();

  /// Distance à vol d'oiseau, en kilomètres.
  double distanceTo(Place other) {
    const r = 6371.0;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(other.lat - lat), dLng = rad(other.lng - lng);
    final a = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat)) * math.cos(rad(other.lat)) * math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.sqrt(a));
  }

  // shortcut: distance routière estimée à 1,25 fois le vol d'oiseau, à remplacer par l'itinéraire calculé côté serveur.
  int roadKmTo(Place other) => math.max(1, (distanceTo(other) * 1.25).round());
}

enum AddressKind { pickup, dropoff }

class SavedAddress {
  SavedAddress(this.label, this.place, this.kind, {this.contact = '', this.isDefault = false, this.id});

  /// Identifiant côté serveur.
  String? id;
  String label;
  Place place;
  AddressKind kind;
  String contact;
  bool isDefault;
}

class Profile {
  Profile(this.name, this.phone, {this.company = '', this.email = ''});
  String name;
  String phone;
  String company;
  String email;

  String get firstName => name.split(' ').first;
}

/// Compte Mobile Money (paiement du chargeur, versement du transporteur).
class MoneyAccount {
  MoneyAccount(this.operator, this.phone, {this.isDefault = false, this.id});

  /// Identifiant côté serveur ; nul pour le compte proposé par défaut (numéro du profil).
  String? id;
  String operator;
  String phone;
  bool isDefault;
}

const mobileMoney = {'mtn': 'MTN MoMo', 'moov': 'Moov Money', 'celtiis': 'Celtiis Cash'};

/// Taux des frais de paiement du serveur par défaut (`payments.fedapay_fee_rate`).
const kDefaultPaymentFeeRate = 0.015;

/// Frais de paiement que le serveur ajoutera à [amount] : arrondis au franc supérieur, comme
/// `customerFeeFor` côté serveur (50 000 × 0,015 donne 750, pas 751).
int estimatePaymentFee(int amount, double rate) {
  if (!rate.isFinite || rate <= 0 || amount <= 0) return 0;
  return double.parse((amount * rate).toStringAsFixed(6)).ceil();
}

/// Catégories de marchandises affichées, avec leur code dans le catalogue du serveur.
const goodsCodes = {'Alimentaire': 'FOOD', 'Matériaux': 'MATERIALS', 'Électroménager': 'APPLIANCES', 'Textile': 'TEXTILE', 'Mobilier': 'FURNITURE', 'Autre': 'OTHER'};

/// Demande en cours de saisie.
class Draft {
  Draft({this.pickup, this.dropoff});

  /// Lieux de chargement et de livraison ; nuls tant qu'ils ne sont pas choisis.
  Place? pickup;
  Place? dropoff;
  RouteDto? route;
  String category = '';
  String? goodsCategoryId;
  /// Poids, obligatoire ; volume facultatif (0 : non renseigné). Le véhicule doit porter les deux.
  int kg = 0;
  double m3 = 0;
  int parcels = 1;
  bool fragile = false;
  final photos = <String>[];
  String? vehicleCategoryId;

  /// Nul : départ dès qu'un transporteur accepte.
  DateTime? scheduled;
  String recipientName = '';
  String recipientPhone = '';
  bool handling = false;

  /// Prix calculé par le serveur pour cette demande. Nul tant qu'il n'est pas (re)calculé.
  QuoteDto? quote;

  /// Course déjà créée pour cette demande (en attente de l'acompte) : un nouvel essai la reprend.
  String? missionId;
  String promoCode = '';
  int revision = 0;

  void invalidateQuote() {
    quote = null;
    missionId = null;
    revision++;
  }

  /// Distance routière renvoyée par le serveur, ou nulle tant qu'elle n'est pas calculée.
  String get distance => _distance(quote?.distanceM ?? route?.distanceM);
  String get routeDistance => _distance(route?.distanceM);

  String _distance(int? metres) {
    if (metres == null) return '—';
    final km = (metres / 1000).toStringAsFixed(1);
    return '${km.endsWith('.0') ? km.substring(0, km.length - 2) : km.replaceAll('.', ',')} km';
  }

  /// Durée de route renvoyée par le serveur.
  String get duration => _duration(quote?.durationS ?? route?.durationS);
  String get routeDuration => _duration(route?.durationS);

  String _duration(int? seconds) {
    if (seconds == null) return '—';
    final minutes = (seconds / 60).ceil();
    return minutes < 60 ? '$minutes min' : '${minutes ~/ 60} h${minutes % 60 == 0 ? '' : ' ${(minutes % 60).toString().padLeft(2, '0')}'}';
  }

  /// Prix du serveur ; 0 tant que la demande n'est pas chiffrée.
  int get price => quote?.totalAmount ?? 0;
  int get priceMin => quote?.priceMin ?? price;
  int get priceMax => quote?.priceMax ?? price;
  int get deposit => quote?.depositAmount ?? price ~/ 2;
  int get discount => quote?.discountAmount ?? 0;

  String get load {
    final weight = kg >= 1000 ? '${_trim(kg / 1000)} t' : '$kg kg';
    return m3 > 0 ? '$weight · ${formatM3(m3)} m³' : weight;
  }
  String get cargo => '$category · $load · $parcels colis';
}

/// Volume lisible : `2,5`, `20` (deux décimales au plus, sans zéros inutiles).
String formatM3(double v) => v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '').replaceAll('.', ',');

String _trim(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1).replaceAll('.', ',');

enum CourseStatus {
  searching('Recherche'),
  enRoute('En route'),
  arrived('Arrivé'),
  delivered('Livrée'),
  cancelled('Annulée');

  const CourseStatus(this.label);
  final String label;
  bool get active => index <= arrived.index;
}

/// Étape affichée au chargeur pour un statut du serveur.
extension MissionStatusView on MissionStatus {
  CourseStatus get courseStatus => switch (this) {
        MissionStatus.pendingDeposit || MissionStatus.searching || MissionStatus.awaitingDecision || MissionStatus.unknown => CourseStatus.searching,
        MissionStatus.accepted || MissionStatus.toPickup || MissionStatus.atPickup || MissionStatus.inTransit => CourseStatus.enRoute,
        MissionStatus.atDestination || MissionStatus.balancePaid => CourseStatus.arrived,
        MissionStatus.delivered || MissionStatus.closed || MissionStatus.disputed => CourseStatus.delivered,
        MissionStatus.cancelled || MissionStatus.expired => CourseStatus.cancelled,
      };

  /// Étape de l'écran de mission du transporteur.
  MissionStep get missionStep => switch (this) {
        MissionStatus.pendingDeposit || MissionStatus.searching || MissionStatus.awaitingDecision || MissionStatus.unknown => MissionStep.offered,
        MissionStatus.accepted || MissionStatus.toPickup || MissionStatus.atPickup => MissionStep.loading,
        MissionStatus.inTransit || MissionStatus.atDestination => MissionStep.arrived,
        MissionStatus.balancePaid => MissionStep.paid,
        MissionStatus.delivered || MissionStatus.closed || MissionStatus.disputed => MissionStep.delivered,
        MissionStatus.cancelled || MissionStatus.expired => MissionStep.declined,
      };
}

/// Lieu d'une course du serveur, pour la carte et les adresses.
Place placeOf(MissionPlace p) => Place(p.address, p.details ?? '', p.location.lat, p.location.lng);

class Course {
  Course({
    required this.ref,
    required this.from,
    required this.to,
    required this.date,
    required this.price,
    required this.vehicle,
    required this.cargo,
    this.status = CourseStatus.searching,
    this.adjustment = 0,
    this.carrier = '',
    this.plate = '',
    this.recipient = '',
    this.operator = 'mtn',
    this.code = '',
    this.id,
    this.serverStatus,
    this.quoteId,
    this.depositAmount,
    this.outstandingAmount = 0,
    this.deliveryCode,
    this.distanceM,
    this.balanceAmount,
  });

  /// Course vide, montrée quand il n'y en a aucune (compte neuf) au lieu de planter.
  factory Course.empty() => Course(ref: '', from: _nowhere, to: _nowhere, date: '', price: 0, vehicle: Vehicle.van, cargo: '');
  static const _nowhere = Place('', '', 0, 0);

  /// Identifiant serveur ; nul pour [Course.empty].
  final String? id;

  /// Statut exact du serveur ([status] en est la version affichée) ; nul pour [Course.empty].
  MissionStatus? serverStatus;

  /// Devis d'origine.
  final String? quoteId;

  /// Acompte fixé par le serveur ; à défaut, la moitié du prix.
  int? depositAmount;

  /// Reste dû après une réclamation : bloque toute nouvelle commande tant qu'il est > 0.
  int outstandingAmount;

  /// Code de livraison donné par le serveur (de IN_TRANSIT au paiement du solde).
  String? deliveryCode;

  /// Distance routière calculée par le serveur ; à défaut, estimée à vol d'oiseau.
  int? distanceM;

  /// Solde fixé par le serveur à l'arrivée à destination (ajustements compris).
  int? balanceAmount;

  /// Dernière position connue du camion, et estimation d'arrivée.
  Place? truck;
  DateTime? etaAt;
  int? etaSeconds;
  int? remainingM;

  final String ref;
  final Place from;
  final Place to;
  final String date;
  final int price;
  final Vehicle vehicle;
  final String cargo;
  CourseStatus status;

  /// Frais imprévus validés par ILT (surpoids, attente).
  int adjustment;
  String carrier;
  String plate;
  String recipient;
  String operator;

  /// Code de livraison à quatre chiffres remis au destinataire.
  final String code;
  int? rating;

  int get deposit => depositAmount ?? price ~/ 2;
  int get total => price + adjustment;
  int get balance => balanceAmount ?? total - deposit;
  String get route => '${from.city} → ${to.city}';
  int get km => distanceM != null ? math.max(1, (distanceM! / 1000).round()) : from.roadKmTo(to);
}

class Notif {
  Notif(this.day, this.icon, this.title, this.text, this.time, this.route, {this.unread = false, this.id, this.args, this.event});

  /// Identifiant côté serveur.
  final String? id;

  /// Argument de [route] (identifiant de la course, onglet de l'accueil…), s'il y en a un.
  final Object? args;

  /// Clé de l'événement côté serveur (`mission.driver_found`…).
  final String? event;
  final String day;
  final IconData icon;
  final String title;
  final String text;
  final String time;
  final String route;
  bool unread;
}

/// Étape d'une mission du transporteur, déduite du statut du serveur (`MissionStatus.missionStep`).
enum MissionStep { offered, declined, loading, arrived, paid, delivered }

/// Mission du transporteur : offre reçue, puis mission acceptée.
class Mission {
  Mission({
    required this.id,
    required this.reference,
    required this.from,
    required this.to,
    required this.status,
    required this.earnings,
    this.scheduledAt,
    this.vehicleCode,
    this.dispatchId,
    this.offerExpiresAt,
    this.offer,
    this.detail,
  });

  /// Offre reçue (`dispatch:request`, `GET /driver/dispatches`).
  factory Mission.fromOffer(AvailableMissionDto o) => Mission(
        id: o.missionId,
        reference: o.reference,
        from: placeOf(o.pickup),
        to: placeOf(o.dropoff),
        status: MissionStatus.searching,
        earnings: o.driverPayoutAmount,
        scheduledAt: o.scheduledAt,
        vehicleCode: o.vehicleCategory.code,
        dispatchId: o.dispatchId,
        offerExpiresAt: o.expiresAt,
        offer: o,
      );

  /// Ligne de la liste des missions (adresses seules, sans coordonnées).
  factory Mission.fromSummary(DriverMissionSummaryDto m) => Mission(
        id: m.id,
        reference: m.reference,
        from: Place(m.pickupAddress, '', 0, 0),
        to: Place(m.dropoffAddress, '', 0, 0),
        status: m.status,
        // Le brut des ajustements (adjustmentsAmount) inclut la commission : seule la part nette
        // revient au transporteur. Sans elle, la rémunération de base seule.
        earnings: m.driverPayoutAmount + (m.adjustmentsPayoutAmount ?? 0),
        scheduledAt: m.scheduledAt,
        vehicleCode: m.vehicleCategory.code,
      );

  /// Mission complète (`GET /driver/missions/:id`).
  factory Mission.fromDetail(DriverMissionDto m) => Mission(
        id: m.id,
        reference: m.reference,
        from: placeOf(m.pickup),
        to: placeOf(m.dropoff),
        status: m.status,
        earnings: m.earnings,
        scheduledAt: m.scheduledAt,
        vehicleCode: m.vehicleCategory.code,
        detail: m,
      );

  final String id;
  final String reference;
  final Place from;
  final Place to;
  MissionStatus status;

  /// Ce que touche le transporteur (FCFA).
  int earnings;
  final DateTime? scheduledAt;
  final String? vehicleCode;

  /// Offre en attente de réponse : identifiant à accepter ou refuser, et fin de l'offre.
  final String? dispatchId;
  final DateTime? offerExpiresAt;

  /// Offre complète (marchandise, distances), tant que la mission n'est pas acceptée.
  final AvailableMissionDto? offer;

  /// Détail complet, une fois chargé.
  DriverMissionDto? detail;

  MissionStep get step => status.missionStep;
  bool get isOffer => dispatchId != null && status == MissionStatus.searching;
  String get route => '${from.city} → ${to.city}';
}

/// Centre de la carte quand aucun lieu ni aucune position n'est connu : Cotonou.
const kDefaultMapCenter = Place('Cotonou', 'Cotonou', 6.3654, 2.4183);

/// Numéro béninois à 10 chiffres, affiché par paires : 01 97 00 00 12.
String formatPhone(String digits) {
  final d = digits.replaceAll(RegExp(r'\D'), '');
  final pairs = [for (var i = 0; i < d.length && i < 10; i += 2) d.substring(i, i + 2 > d.length ? d.length : i + 2)];
  return pairs.join(' ');
}

/// Numéro local à 10 chiffres → format international du serveur : +2290197000012.
String intlPhone(String digits) => '+229${digits.replaceAll(RegExp(r'\D'), '')}';

/// Format international du serveur → numéro local à 10 chiffres.
String localPhone(String intl) {
  final d = intl.replaceAll(RegExp(r'\D'), '');
  return d.startsWith('229') && d.length > 10 ? d.substring(3) : d;
}

/// Entier groupé par milliers avec espace fine insécable : 108 000.
String formatNumber(int n) => n.abs().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ' ');

/// Montant en francs CFA : 108 000 FCFA.
String money(int n) => '${formatNumber(n)} FCFA';
