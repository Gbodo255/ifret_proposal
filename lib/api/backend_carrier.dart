import 'backend.dart';

/// Appels du transporteur pour les lots 5, 6, 8 et 9 : disponibilité (`/driver/availability`),
/// positions (`POST /driver/locations`, en secours du temps réel), offres (`/driver/dispatches`),
/// étapes de mission (`/driver/missions/:id/...`), QR du solde, notation du chargeur, annulation,
/// gains (`/carrier/balance`, `/carrier/ledger`) et retraits (`/carrier/payouts`).
///
/// Profil : `ApiProfile.carrier` (le transporteur conduit lui-même, pas de profil DRIVER).
/// Retraits : `idempotencyKey` obligatoire. Rempli par l'agent transporteur (branche `mob/carrier`).
extension BackendCarrier on Backend {}
