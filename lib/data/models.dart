import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../api/dto.dart' show AvailableMissionDto, DriverMissionDto, DriverMissionSummaryDto, MissionPlace, MissionStatus, QuoteDto;

enum Role { chargeur, transporteur }

/// Les quatre catégories de véhicules illustrées dans la maquette.
enum Vehicle {
  tricycle('Tricycle', 'Tricycle', 'Petits colis, courtes distances', 'assets/images/vehicule_tricycle.jpg', 90, 500, 'TRICYCLE'),
  van('Camionnette', 'Camionnette', 'Cartons, sacs · jusqu’à 1,5 t', 'assets/images/vehicule_camionnette.jpg', 150, 1500, 'VAN'),
  truck('Camion', 'Camion 10 t bâché', 'Palettes, matériaux · jusqu’à 10 t', 'assets/images/vehicule_camion.jpg', 240, 10000, 'TRUCK_10T'),
  semi('Semi', 'Semi-remorque', 'Gros volumes · jusqu’à 30 t', 'assets/images/vehicule_semi.jpg', 380, 30000, 'SEMI_TRAILER');

  const Vehicle(this.short, this.name, this.capacity, this.asset, this.ratePerKm, this.maxKg, this.code);

  /// Code de la catégorie dans le catalogue du serveur.
  final String code;
  static Vehicle? ofCode(String code) => values.where((v) => v.code == code).firstOrNull;
  final String short;
  final String name;
  final String capacity;
  final String asset;

  /// Tarif de démonstration, en FCFA par kilomètre.
  final int ratePerKm;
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

  /// Identifiant côté serveur ; nul en démonstration.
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

  /// Identifiant côté serveur ; nul en démonstration.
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
  Draft({Place? pickup, this.dropoff}) : pickup = pickup ?? Mock.port;
  Place pickup;
  Place? dropoff;
  String category = 'Matériaux';
  bool byWeight = true;
  int kg = 8000;
  int m3 = 40;
  int parcels = 120;
  bool fragile = false;
  final photos = <String>[];
  Vehicle vehicle = Vehicle.truck;

  /// Nul : départ dès qu'un transporteur accepte.
  DateTime? scheduled;
  String recipientName = 'Aïcha Bio';
  String recipientPhone = '0196000034';
  bool handling = true;

  /// Prix calculé par le serveur pour cette demande. Nul en démonstration, ou à recalculer.
  QuoteDto? quote;

  /// Course déjà créée pour cette demande (en attente de l'acompte) : un nouvel essai la reprend.
  String? missionId;
  String promoCode = '';

  Place get to => dropoff ?? Mock.arzeke;
  int get km => quote != null ? math.max(1, (quote!.distanceM / 1000).round()) : pickup.roadKmTo(to);

  /// Durée de route : celle du serveur, sinon 55 km/h de moyenne.
  String get duration {
    final minutes = quote != null ? (quote!.durationS / 60).round() : (km / 55 * 60).round();
    return minutes < 60 ? '$minutes min' : 'environ ${minutes ~/ 60} h${minutes % 60 >= 30 ? ' 30' : ''}';
  }

  /// Prix de démonstration (distance × tarif du véhicule) quand le serveur n'a pas chiffré la demande.
  int get price => quote?.totalAmount ?? math.max(3000, (km * vehicle.ratePerKm / 1000).round() * 1000);
  int get priceMin => quote?.priceMin ?? (price * .8 / 1000).round() * 1000;
  int get priceMax => quote?.priceMax ?? (price * 1.2 / 1000).round() * 1000;
  int get deposit => quote?.depositAmount ?? price ~/ 2;
  int get discount => quote?.discountAmount ?? 0;

  String get load => byWeight ? (kg >= 1000 ? '${_trim(kg / 1000)} t' : '$kg kg') : '$m3 m³';
  String get cargo => '$category · $load · $parcels colis';
}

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
    this.recipient = 'Aïcha Bio',
    this.operator = 'mtn',
    this.code = '4729',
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
  factory Course.empty() => Course(ref: '', from: Mock.cotonou, to: Mock.cotonou, date: '', price: 0, vehicle: Vehicle.van, cargo: '');

  /// Identifiant serveur ; nul en démonstration.
  final String? id;

  /// Statut exact du serveur ([status] en est la version affichée) ; nul en démonstration.
  MissionStatus? serverStatus;

  /// Devis d'origine.
  final String? quoteId;

  /// Acompte fixé par le serveur ; à défaut, la moitié du prix (démonstration).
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

class ChatLine {
  const ChatLine(this.text, this.time, {this.me, this.photo});
  final String text;
  final String time;

  /// Nul : événement de la course, pas un message.
  final bool? me;
  final String? photo;
}

class Conversation {
  Conversation(this.id, this.name, this.subtitle, this.lines, {this.verified = true, this.phone = '', this.unread = 0, this.active = false, this.role = Role.chargeur});
  final String id;
  final String name;
  final String subtitle;
  final List<ChatLine> lines;
  final bool verified;
  final String phone;
  int unread;

  /// Rattachée à une course en cours.
  final bool active;

  /// Rôle qui voit cette conversation.
  final Role role;
  bool typing = false;

  ChatLine? get last => lines.lastWhere((l) => l.me != null, orElse: () => lines.last);
}

class Notif {
  Notif(this.day, this.icon, this.title, this.text, this.time, this.route, {this.unread = false, this.id, this.args, this.event});

  /// Identifiant côté serveur ; nul en démonstration.
  final String? id;

  /// Argument de [route] (identifiant de la course, onglet de l'accueil…), s'il y en a un.
  final Object? args;

  /// Clé de l'événement côté serveur (`mission.driver_found`…) ; nulle en démonstration.
  final String? event;
  final String day;
  final IconData icon;
  final String title;
  final String text;
  final String time;
  final String route;
  bool unread;
}

/// Mission proposée au transporteur, puis suivie jusqu'à la livraison.
/// En mode serveur, l'étape vient du statut de la [Mission] (`MissionStatus.missionStep`).
enum MissionStep { offered, declined, loading, arrived, paid, delivered }

/// Mission du transporteur en mode serveur : offre reçue, puis mission acceptée.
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

class Payout {
  const Payout(this.route, this.detail, this.amount, this.state);
  final String route;
  final String detail;
  final int amount;
  final String state;
}

/// Lieux de démonstration (Bénin).
abstract final class Mock {
  static const port = Place('Port autonome de Cotonou', 'Magasin B, portail 3 · Cotonou', 6.3486, 2.4313);
  static const arzeke = Place('Marché Arzèkè', 'Parakou', 9.3300, 2.6283);
  static const akpakpa = Place('Entrepôt Akpakpa', 'Rue 1204, Akpakpa, Cotonou', 6.3622, 2.4551);
  static const dantokpa = Place('Boutique Dantokpa', 'Marché Dantokpa, allée 7, Cotonou', 6.3705, 2.4330);
  static const bohicon = Place('Marché de Bohicon', 'Bohicon', 7.1783, 2.0667);
  static const calavi = Place('Carrefour Kpota', 'Abomey-Calavi', 6.4485, 2.3557);
  static const seme = Place('Sèmè-Kraké', 'Sèmè', 6.3780, 2.6930);
  static const portoNovo = Place('Grand marché', 'Porto-Novo', 6.4969, 2.6289);
  static const ouidah = Place('Gare routière', 'Ouidah', 6.3631, 2.0851);
  static const cotonou = Place('Cotonou', 'Cotonou', 6.3654, 2.4183);
}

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
