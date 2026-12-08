/// Réglages de connexion au serveur, fixés à la compilation depuis le fichier `.env`
/// (modèle commenté : `.env.example`) :
///
/// ```sh
/// flutter run --dart-define-from-file=.env
/// ```
///
/// Pour changer d'environnement, on modifie `ENV` dans `.env` puis on relance l'app.
abstract final class ApiConfig {
  /// Environnement : `local`, `staging` ou `prod`.
  static const env = String.fromEnvironment('ENV', defaultValue: 'local');

  /// Adresse imposée (facultative), qui remplace celle de l'environnement. Exemple : un vrai
  /// téléphone sur le serveur local, `http://<IP du PC>:3000`.
  static const _baseUrlOverride = String.fromEnvironment('API_BASE_URL');

  /// Racine du serveur, sans `/api/v1`. En local, l'émulateur Android joint la machine hôte par 10.0.2.2.
  /// Un `ENV` inconnu arrête l'app dès le lancement, plutôt que de viser le mauvais serveur.
  static String get baseUrl {
    if (_baseUrlOverride.isNotEmpty) return _baseUrlOverride;
    return switch (env) {
      'local' => 'http://10.0.2.2:3000',
      'staging' => 'https://api-staging.i-fret.com',
      'prod' => 'https://api.i-fret.com',
      _ => throw StateError('ENV inconnu : « $env ». Valeurs possibles dans .env : local, staging ou prod.'),
    };
  }

  /// Développement local seulement : hôte qui remplace celui des liens d'envoi de fichiers.
  /// Le serveur signe ses liens pour `minio:9000`, nom joignable depuis Docker mais pas depuis
  /// le téléphone ; on envoie alors à cet hôte en gardant l'en-tête Host signé.
  /// Exemple, dans `.env` : `UPLOAD_HOST=10.0.2.2:9000`.
  static const uploadHost = String.fromEnvironment('UPLOAD_HOST');
}
