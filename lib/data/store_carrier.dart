part of 'store.dart';

// Transporteur, mode serveur (lots 5, 6, 8 et 9) : disponibilité, envoi des positions, offres,
// étapes de mission (photos, ajustements, QR du solde, code de livraison), annulation, notation
// du chargeur, gains, relevé et retraits.
// Rempli par l'agent transporteur (branche `mob/carrier`).

/// Ce que le serveur dit de l'activité du transporteur.
class CarrierState {
  /// Oublie tout (déconnexion).
  void clear() {}
}

extension StoreCarrier on AppStore {
  /// Recharge les données du transporteur (appelé par `refresh`, une fois le dossier actif).
  Future<void> _refreshCarrier() async {}

  /// Abonnements au temps réel du transporteur (`dispatch:request`, `dispatch:withdrawn`,
  /// `mission:status`, `mission:adjustment`, `payment:status`, `carrier:balance`).
  List<StreamSubscription<Object?>> _carrierListeners(Realtime rt) => const [];
}
