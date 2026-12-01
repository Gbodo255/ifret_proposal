import 'package:flutter/widgets.dart';

import 'data/models.dart';

export 'data/models.dart' show Role;

/// Noms des routes. Les écrans d'un rôle sont rangés sous sa coque à onglets :
/// ouvrir `/chargeur/suivi` par lien direct empile donc l'accueil dessous.
abstract final class R {
  static const splash = '/';
  static const gate = '/localisation';
  static const onboarding = '/bienvenue';
  static const compte = '/compte';
  static const telephone = '/inscription';
  static const code = '/inscription-code';
  static const identite = '/inscription-profil';
  static const conditions = '/conditions';
  static const connexion = '/connexion';
  static const oubli = '/mot-de-passe-oublie';
  static const oubliCode = '/mot-de-passe-code';
  static const nouveauMdp = '/mot-de-passe-nouveau';

  // Compte, communs aux deux rôles.
  static const infos = '/mon-compte';
  static const comptes = '/mon-compte-paiement';
  static const codeApp = '/mon-compte-code';
  static const chat = '/conversation';

  static const c = '/chargeur';
  static const cTrajet = '/chargeur/trajet';
  static const cMarchandise = '/chargeur/marchandise';
  static const cVehicule = '/chargeur/vehicule';
  static const cDetails = '/chargeur/details';
  static const cRecap = '/chargeur/recap';
  static const cPaiement = '/chargeur/paiement';
  static const cRecherche = '/chargeur/recherche';
  static const cSuivi = '/chargeur/suivi';
  static const cChat = '/chargeur/chat';
  static const cSolde = '/chargeur/solde';
  static const cNotation = '/chargeur/notation';
  static const cRecu = '/chargeur/recu';
  static const cAnnulation = '/chargeur/annulation';
  static const cAdresses = '/chargeur/adresses';
  static const cAdresse = '/chargeur/adresse';
  static const cSignalement = '/chargeur/signalement';
  static const cParametres = '/chargeur/parametres';
  static const cNotifications = '/chargeur/notifications';
  static const cAide = '/chargeur/aide';

  // Mode serveur (lots 4 à 11), écrans branchés par les agents chargeur et transversal.
  /// Détail d'une course (argument : identifiant serveur).
  static const cCourse = '/chargeur/course';
  /// Blocage : un montant reste dû sur une course passée (409 OUTSTANDING_BALANCE).
  static const cMontantDu = '/chargeur/montant-du';
  /// Paiement en cours : demande envoyée au téléphone (ou widget KKiaPay en secours), puis attente
  /// de la confirmation du serveur.
  static const cPaiementEnCours = '/chargeur/paiement-en-cours';
  /// Choix de l'opérateur et du numéro à débiter pour un paiement connu (argument : PayRequest).
  static const cPayer = '/chargeur/payer';
  /// Saisie du code court (ou scan du QR) du transporteur pour payer le solde sur place.
  static const cSoldeCode = '/chargeur/solde-code';
  /// Ajustement déclaré par le transporteur : accepter ou refuser.
  static const cAjustement = '/chargeur/ajustement';
  /// Réclamation sur une course livrée (48 h).
  static const cReclamation = '/chargeur/reclamation';
  /// Mes signalements et leur suivi.
  static const cSignalements = '/chargeur/signalements';

  static const t = '/transporteur';
  static const tVehicule = '/inscription-vehicule';
  static const tDossier = '/inscription-dossier';
  static const tAttente = '/dossier-en-attente';
  static const tMission = '/transporteur/mission';
  static const tChargement = '/transporteur/chargement';
  static const tArrivee = '/transporteur/arrivee';
  static const tLivraison = '/transporteur/livraison';
  static const tNotation = '/transporteur/notation';
  static const tSignalement = '/transporteur/signalement';
  static const tParametres = '/transporteur/parametres';
  static const tNotifications = '/transporteur/notifications';
  static const tAide = '/transporteur/aide';

  // Mode serveur (lots 4 à 11), écrans branchés par les agents transporteur et transversal.
  /// Offres reçues, à accepter ou refuser.
  static const tOffres = '/transporteur/offres';
  /// QR et code court du solde à montrer au chargeur.
  static const tSoldeQr = '/transporteur/solde-qr';
  /// Déclaration d'un ajustement (surpoids, attente, colis en plus).
  static const tAjustement = '/transporteur/ajustement';
  /// Annulation d'une mission acceptée.
  static const tAnnulation = '/transporteur/annulation';
  /// Demande de retrait des gains.
  static const tRetrait = '/transporteur/retrait';
  /// Relevé des gains et des retraits.
  static const tReleve = '/transporteur/releve';
  /// Réclamation sur une mission livrée (48 h).
  static const tReclamation = '/transporteur/reclamation';
  /// Mes signalements et leur suivi.
  static const tSignalements = '/transporteur/signalements';

  // Communs, mode serveur.
  /// Conditions d'utilisation et politique de confidentialité en vigueur.
  static const legal = '/documents-legaux';
}

extension Nav on BuildContext {
  void go(String route, {Object? args}) => Navigator.pushNamed(this, route, arguments: args);

  /// Remplace toute la pile : changement de rôle, fin de parcours, déconnexion.
  void reset(String route, {Object? args}) => Navigator.pushNamedAndRemoveUntil(this, route, (_) => false, arguments: args);

  /// Fin d'un parcours : revient à la coque du rôle, sur l'onglet voulu.
  void home(Role role, {int tab = 0}) => reset(role == Role.chargeur ? R.c : R.t, args: tab);

  /// Argument de la route courante, ignoré s'il n'a pas le type attendu (lien direct).
  T? arg<T>() {
    final args = ModalRoute.of(this)?.settings.arguments;
    return args is T ? args : null;
  }
}
