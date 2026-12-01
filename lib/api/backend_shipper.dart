import 'backend.dart';

/// Appels du chargeur pour les lots 6 à 9 : commande d'une course (`POST /missions`), liste et
/// détail, annulation (aperçu puis annulation), reçus, ajustements (accepter, refuser), notation,
/// réclamation, et paiements KKiaPay (`POST /missions/:id/payments`, `/payments/:id/check`,
/// `GET /payments/:id`).
///
/// Profil : `ApiProfile.shipper`. Paiements : `idempotencyKey` obligatoire
/// (`ApiClient.newIdempotencyKey()`, la même clé pour rejouer la même tentative).
/// Rempli par l'agent chargeur (branche `mob/shipper`).
extension BackendShipper on Backend {}
