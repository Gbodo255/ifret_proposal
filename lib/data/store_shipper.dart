part of 'store.dart';

// Chargeur, mode serveur (lots 6 à 9) : commande d'une course, paiements KKiaPay (acompte, solde,
// reste dû), recherche, suivi en direct, ajustements, annulation, reçus, notation, réclamation.
// Les écrans gardent un seul chemin : en démonstration, les méthodes gardent le comportement en mémoire.
// Rempli par l'agent chargeur (branche `mob/shipper`).

/// Ce que le serveur dit des courses du chargeur, au-delà de [AppStore.courses].
class ShipperState {
  /// Oublie tout (déconnexion).
  void clear() {}
}

extension StoreShipper on AppStore {
  /// Recharge les données du chargeur (appelé par `refresh`).
  Future<void> _refreshShipper() async {}

  /// Abonnements au temps réel du chargeur (`mission:status`, `mission:location`,
  /// `mission:adjustment`, `payment:status`), ouverts à la connexion.
  List<StreamSubscription<Object?>> _shipperListeners(Realtime rt) => const [];
}
