import 'dart:async';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart' show DateUtils;
import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/backend.dart';
import '../api/phone_auth.dart';
import '../api/realtime.dart';
import '../routes.dart';
import '../services/push.dart';
import 'models.dart';

export 'models.dart';

part 'store_api.dart';
part 'store_carrier.dart';
part 'store_comms.dart';
part 'store_shipper.dart';

String _hhmm([DateTime? d]) {
  final t = d ?? DateTime.now();
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

/// État de l'application. Tout vient du serveur [api] : le compte, les adresses, les comptes
/// Mobile Money, le prix et le dossier transporteur (`store_api.dart`), puis, par domaine, les
/// courses et paiements du chargeur (`store_shipper.dart`), la conduite, les missions et les gains
/// du transporteur (`store_carrier.dart`), la messagerie, les notifications, le push et les
/// signalements (`store_comms.dart`). [realtime] pousse les changements pendant la session.
class AppStore extends ChangeNotifier {
  AppStore({required this.api, this._phoneAuth, this.realtime}) {
    api.client.onSessionExpired = () {
      // Session perdue : le jeton push ne peut plus être retiré chez le serveur (DELETE refusé).
      // Supprimé chez Firebase, il devient invalide et le serveur l'oublie au prochain envoi refusé.
      unawaited(comms.push?.deleteToken());
      _clearAccount();
      onSignedOut?.call();
    };
  }

  final Backend api;

  /// Événements du serveur (Socket.IO) ; nul dans la plupart des tests.
  final Realtime? realtime;

  /// Abonnements au temps réel de la session, coupés à la déconnexion.
  final _subscriptions = <StreamSubscription<Object?>>[];

  /// État venu du serveur, un objet par domaine (voir les fichiers `store_*.dart`).
  final shipping = ShipperState();
  final driving = CarrierState();
  final comms = CommsState();

  PhoneAuth? _phoneAuth;

  /// Envoi et vérification du code SMS par Firebase (voir [PhoneAuth.fromConfig]).
  PhoneAuth get phoneAuth => _phoneAuth ??= PhoneAuth.fromConfig();

  /// Appelé quand la session expire : l'app revient à l'accueil.
  VoidCallback? onSignedOut;

  Role role = Role.chargeur;

  /// Position de l'appareil, connue une fois la localisation autorisée.
  Place? here;

  final chargeur = Profile('', '');
  final transporteur = Profile('', '');
  Profile profileOf(Role r) => r == Role.chargeur ? chargeur : transporteur;
  Profile get me => profileOf(role);

  final addresses = <SavedAddress>[];

  final _accounts = {Role.chargeur: <MoneyAccount>[], Role.transporteur: <MoneyAccount>[]};
  List<MoneyAccount> accountsOf(Role r) => _accounts[r]!;
  /// Compte par défaut. Sans compte enregistré : le numéro du profil chez MTN, proposé par défaut.
  MoneyAccount accountOf(Role r) => accountsOf(r).where((a) => a.isDefault).firstOrNull ?? accountsOf(r).firstOrNull ?? MoneyAccount('mtn', profileOf(r).phone);
  MoneyAccount get account => accountOf(Role.chargeur);

  final settings = {'push': true, 'sms': true, 'promo': false, 'bio': true, 'son': true, 'retour': false};

  /// Code demandé à l'ouverture de l'app ; vide : désactivé.
  String appCode = '';
  int radiusKm = 25;
  String navApp = 'Google Maps';

  // ───────────── Chargeur ─────────────

  Draft draft = Draft();

  /// Courses du chargeur, chargées depuis le serveur.
  final courses = <Course>[];

  /// Course en cours la plus récente, s'il y en a une.
  Course? get activeCourse => courses.where((c) => c.status.active).firstOrNull;

  /// Course [ref] (référence ou identifiant serveur), sinon la course en cours, sinon la plus récente.
  /// Sans aucune course (compte neuf) : une course vide, pour ne pas planter.
  Course course(String? ref) => courseExact(ref) ?? activeCourse ?? courses.firstOrNull ?? Course.empty();

  /// La course de référence ou d'identifiant [ref], sans repli : nulle si elle n'est pas chargée.
  /// Pour payer ou suivre, jamais une autre course que celle demandée.
  Course? courseExact(String? ref) => ref == null ? null : courses.where((c) => c.ref == ref || (c.id != null && c.id == ref)).firstOrNull;

  /// Nouvelle demande : part de l'adresse de chargement par défaut (ou de la position), livraison à choisir.
  void newDraft() => update(() => draft = Draft(pickup: addresses.where((a) => a.kind == AddressKind.pickup && a.isDefault).firstOrNull?.place ?? here));

  // ───────────── Transporteur ─────────────

  bool online = false;
  Vehicle vehicle = Vehicle.truck;
  String plate = '';
  String capacity = '';
  final vehiclePhotos = <String>[];

  // ───────────── Serveur ─────────────

  /// Preuve que le numéro a reçu le SMS, entre le code et la création du compte (ou du mot de passe).
  String? phoneToken;

  /// Écran où reprendre une session enregistrée, trouvé au lancement.
  String? resumeRoute;

  List<VehicleCategoryDto> vehicleCategories = const [];
  List<GoodsCategoryDto> goodsCategories = const [];
  AppConfigDto? orderConfig;

  /// Opérateurs Mobile Money acceptés pour payer (clés de [mobileMoney]), d'après `GET /config`.
  List<String> enabledOperators = mobileMoney.keys.toList();

  /// Taux des frais de paiement ajoutés au montant (`paymentFeeRate` de `GET /config`).
  /// Avant la réponse du serveur, son taux par défaut.
  double paymentFeeRate = kDefaultPaymentFeeRate;

  /// Numéro local de l'assistance ILT (`supportPhone` de `GET /config`) ; nul tant qu'il n'est pas configuré.
  String? supportPhone;

  /// Frais de paiement estimés pour [amount], comme le serveur les calcule.
  int paymentFee(int amount) => estimatePaymentFee(amount, paymentFeeRate);

  /// Dossier transporteur : DRAFT, PENDING_VERIFICATION, CHANGES_REQUESTED, ACTIVE, REJECTED, SUSPENDED.
  String? carrierStatus;

  /// Motif donné par ILT quand le dossier est refusé ou à compléter.
  String? verificationReason;
  int verificationHours = 24;
  String? vehicleId;

  /// Pièces refusées par ILT : type → motif.
  final rejectedDocuments = <String, String>{};

  /// Photos du véhicule déjà envoyées au serveur.
  final _sentPhotos = <String>{};

  /// Pièces du dossier déjà fournies (types du serveur : ID_CARD, DRIVING_LICENSE…).
  final documents = <String>{};
  int? shipperRating;

  // ───────────── Notifications ─────────────

  final _notifs = {Role.chargeur: <Notif>[], Role.transporteur: <Notif>[]};
  List<Notif> notifsOf(Role r) => _notifs[r]!;
  /// Non lues : le compteur du serveur s'il est connu (la liste n'en montre qu'une page).
  int unreadNotifs(Role r) => (r == role ? comms.unreadNotifications : null) ?? notifsOf(r).where((n) => n.unread).length;

  /// Applique une modification et prévient les écrans affichés.
  void update(VoidCallback change) {
    change();
    notifyListeners();
  }
}

/// Donne le magasin à tous les écrans, qui se redessinent à chaque changement.
class StoreScope extends InheritedNotifier<AppStore> {
  const StoreScope({super.key, required AppStore store, required super.child}) : super(notifier: store);
}

extension StoreContext on BuildContext {
  AppStore get store => dependOnInheritedWidgetOfExactType<StoreScope>()!.notifier!;
}
