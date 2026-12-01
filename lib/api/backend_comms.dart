import 'backend.dart';

/// Appels communs aux deux rôles pour le lot 4 et la suite : messagerie (`/conversations`),
/// notifications paginées, appareils pour le push (`POST/DELETE /me/devices`), signalements
/// (`/reports`) et documents légaux en vigueur (`/legal/*/current`).
///
/// Profil : celui du rôle affiché quand la route l'exige (signalements).
/// Rempli par l'agent transversal (branche `mob/comms`).
extension BackendComms on Backend {}
