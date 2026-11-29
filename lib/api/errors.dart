/// Erreur rendue par le serveur (`{ error: { code, message, details } }`) ou par le réseau.
class ApiException implements Exception {
  const ApiException(this.status, this.code, this.message, {this.details});
  const ApiException.network() : status = 0, code = 'NETWORK', message = '', details = null;

  final int status;
  final String code;
  final String message;
  final Object? details;

  bool get isNetwork => code == 'NETWORK';

  /// Message à montrer à l'utilisateur, en français.
  String get userMessage => switch (code) {
        'NETWORK' => 'Le serveur ne répond pas. Vérifie ta connexion et réessaie.',
        'INVALID_CREDENTIALS' => 'Numéro ou mot de passe incorrect.',
        'ACCOUNT_LOCKED' || 'LOCKED' => 'Trop d’essais. Réessaie dans quelques minutes.',
        'ACCOUNT_SUSPENDED' => 'Ce compte est suspendu. Contacte l’assistance ILT.',
        'PHONE_ALREADY_REGISTERED' => 'Ce numéro a déjà un compte. Connecte-toi.',
        'PHONE_VERIFICATION_INVALID' || 'INVALID_FIREBASE_TOKEN' || 'SMS_SESSION_EXPIRED' => 'Le code a expiré. Demande un nouveau code.',
        'SMS_INVALID_CODE' => 'Code incorrect. Vérifie les 6 chiffres reçus par SMS.',
        'SMS_INVALID_PHONE' => 'Ce numéro n’est pas valide.',
        'SMS_TOO_MANY' => 'Trop de codes demandés pour ce numéro. Réessaie plus tard.',
        'SMS_FAILED' => 'Le code n’a pas pu être envoyé. Réessaie dans un instant.',
        'PASSWORD_TOO_WEAK' => 'Le mot de passe doit compter au moins 8 caractères.',
        'LEGAL_ACCEPTANCE_REQUIRED' => 'Accepte les conditions d’utilisation pour continuer.',
        'RATE_LIMITED' => 'Trop de demandes. Patiente un instant.',
        'CITY_NOT_SERVED' => 'i-fret n’est pas encore ouvert dans cette ville.',
        'FORBIDDEN_GOODS' => 'Cette marchandise ne peut pas être transportée par i-fret.',
        'NO_VEHICLE_FOR_LOAD' => 'Aucun véhicule ne peut porter cette charge.',
        'ROUTE_NOT_FOUND' => 'Aucun itinéraire trouvé entre ces deux adresses.',
        'PRICING_NOT_AVAILABLE' => 'Le prix n’est pas disponible pour le moment.',
        'SCHEDULE_TOO_FAR' => 'Cette date est trop lointaine.',
        'QUOTE_EXPIRED' => 'Le prix a expiré. Il a été recalculé.',
        'PROMO_CODE_INVALID' => 'Ce code promo n’est pas valable.',
        'PLATE_ALREADY_REGISTERED' => 'Cette plaque est déjà enregistrée.',
        'VERIFICATION_INCOMPLETE' => 'Le dossier est incomplet : ajoute les pièces manquantes.',
        'INVALID_STATUS_TRANSITION' => 'Le dossier ne peut plus être modifié pour l’instant.',
        'VALIDATION_FAILED' => 'Certaines informations ne sont pas valides.',
        _ => 'Une erreur est survenue. Réessaie dans un instant.',
      };

  @override
  String toString() => 'ApiException($status, $code, $message)';
}
