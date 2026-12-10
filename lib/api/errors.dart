/// Erreur rendue par le serveur (`{ error: { code, message, details } }`) ou par le réseau.
class ApiException implements Exception {
  const ApiException(this.status, this.code, this.message, {this.details, this.requestId}) : cause = null;
  const ApiException.network([this.cause]) : status = 0, code = 'NETWORK', message = '', details = null, requestId = null;

  final int status;
  final String code;
  final String message;
  final Object? details;

  /// `error.requestId` du serveur : la même valeur que `x-request-id` dans ses logs.
  final String? requestId;

  /// Erreur réseau d'origine (délai dépassé, connexion refusée, certificat…), pour le journal.
  final Object? cause;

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
        'SMS_UNAVAILABLE' => 'La vérification par SMS n’est pas disponible sur cet appareil. Mets l’application à jour ou contacte l’assistance ILT.',
        'PASSWORD_TOO_WEAK' => 'Le mot de passe doit compter au moins 8 caractères.',
        'LEGAL_ACCEPTANCE_REQUIRED' => 'Accepte les conditions d’utilisation pour continuer.',
        'RATE_LIMITED' => _retryLater,
        'CITY_NOT_SERVED' => 'i-fret n’est pas encore ouvert dans cette ville.',
        'FORBIDDEN_GOODS' => 'Cette marchandise ne peut pas être transportée par i-fret.',
        'NO_VEHICLE_FOR_LOAD' => 'Aucun véhicule ne peut porter cette charge.',
        'ROUTE_NOT_FOUND' => 'Aucun itinéraire trouvé entre ces deux adresses.',
        'PRICING_NOT_AVAILABLE' => 'Le prix n’est pas disponible pour le moment.',
        'DRAFT_CHANGED' => 'La demande a changé. Vérifie les informations et recalcule le prix.',
        'CONFIG_UNAVAILABLE' => 'Les réglages ne sont pas disponibles. Réessaie dans un instant.',
        'SCHEDULE_TOO_FAR' => 'Cette date est trop lointaine.',
        'QUOTE_EXPIRED' => 'Le prix a expiré. Il a été recalculé.',
        'PROMO_CODE_INVALID' => 'Ce code promo n’est pas valable.',
        'PLATE_ALREADY_REGISTERED' => 'Cette plaque est déjà enregistrée.',
        'VERIFICATION_INCOMPLETE' => 'Le dossier est incomplet : ajoute les pièces manquantes.',
        'INVALID_STATUS_TRANSITION' => 'Le dossier ne peut plus être modifié pour l’instant.',
        'VALIDATION_FAILED' => 'Certaines informations ne sont pas valides.',
        // Chargeur : commande, paiements, suivi, fin de course.
        'OUTSTANDING_BALANCE' => 'Un montant reste dû sur une course passée. Règle-le avant de commander.',
        'PAYMENT_NOT_DUE' => 'Aucun paiement n’est attendu pour cette course pour l’instant.',
        'BALANCE_NOT_DUE' => 'Le solde n’est pas encore payable : un ajustement attend une décision.',
        'INVALID_PAYMENT_QR' => 'Ce code n’est pas valable. Demande au transporteur un nouveau code.',
        'PAYMENT_MODE_UNAVAILABLE' => 'Ce moyen de paiement n’est pas disponible pour le moment.',
        'PAYMENT_IN_PROGRESS' => 'Un paiement est déjà en cours pour cette course.',
        'PAYMENT_ALREADY_CONFIRMED' => 'Ce paiement est déjà confirmé.',
        'PROVIDER_UNAVAILABLE' => 'Le service de paiement ne répond pas. Réessaie dans un instant.',
        'PAYMENT_REFUSED' => 'Le paiement a été refusé. Vérifie le numéro et l’opérateur choisis, puis réessaie.',
        'RESOURCE_BUSY' => 'Le reçu est en préparation. Réessaie dans quelques secondes.',
        'MISSION_NOT_CANCELLABLE' => 'Cette course ne peut plus être annulée.',
        'INVALID_MISSION_TRANSITION' || 'CONFLICT' => 'La course a changé d’étape entre-temps. Recharge et réessaie.',
        'DISPUTE_ALREADY_OPEN' => 'Une réclamation est déjà ouverte pour cette course.',
        'CLAIM_WINDOW_CLOSED' => 'Le délai de 48 h pour une réclamation est passé.',
        'RATING_NOT_ALLOWED' => 'Cette course ne peut pas (ou plus) être notée.',
        // Transporteur : conduite, missions, retraits.
        'DRIVER_NOT_ELIGIBLE' => 'Tu ne peux pas encore passer en ligne.',
        'MISSION_ALREADY_TAKEN' => 'Trop tard : un autre transporteur a pris cette mission.',
        'MISSION_CONFLICT' => 'Tu as déjà une mission à ce moment-là.',
        'NOT_AT_LOCATION' => 'Tu n’es pas encore sur place. Approche-toi de l’adresse.',
        'PHOTOS_REQUIRED' => 'Ajoute les photos demandées avant de continuer.',
        'ADJUSTMENT_TOO_HIGH' => 'Ce montant dépasse le plafond autorisé pour un ajustement.',
        'INVALID_DELIVERY_CODE' => 'Code de livraison incorrect.',
        'DELIVERY_CODE_LOCKED' => 'Code incorrect trop de fois. Appelle l’assistance ILT.',
        'OUT_OF_SERVICE_AREA' => 'Tu es hors de la zone desservie par i-fret.',
        'PAYOUT_BELOW_MINIMUM' => 'Le montant est sous le minimum de retrait.',
        'INSUFFICIENT_BALANCE' => 'Ton solde ne suffit pas pour ce retrait.',
        'PAYOUT_ACCOUNT_REQUIRED' => 'Ajoute d’abord un compte de versement Mobile Money.',
        _ => 'Une erreur est survenue. Réessaie dans un instant.',
      };

  /// `details.retryAfterSeconds` du serveur, quand il le donne.
  int? get retryAfterSeconds {
    final d = details;
    final v = d is Map ? d['retryAfterSeconds'] : null;
    return v is num ? v.ceil() : null;
  }

  String get _retryLater {
    final s = retryAfterSeconds;
    if (s == null || s <= 0) return 'Trop de demandes. Patiente un instant.';
    if (s < 60) return 'Trop de demandes. Réessaie dans $s s.';
    final m = (s / 60).ceil();
    if (m < 60) return 'Trop de demandes. Réessaie dans $m min.';
    final h = (m / 60).ceil();
    return 'Trop de demandes. Réessaie dans $h h.';
  }

  @override
  String toString() => 'ApiException($status, $code, $message${requestId == null ? '' : ', requestId: $requestId'}${cause == null ? '' : ', cause: $cause'})';
}
