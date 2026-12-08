/// Réglages de connexion au serveur, fixés à la compilation :
///
/// ```sh
/// flutter run --dart-define=DATA_SOURCE=api --dart-define=API_BASE_URL=http://10.0.2.2:3000
/// ```
///
/// Sans `DATA_SOURCE=api`, l'application garde ses données de démonstration en mémoire.
abstract final class ApiConfig {
  static const dataSource = String.fromEnvironment('DATA_SOURCE', defaultValue: 'demo');
  static bool get enabled => dataSource == 'api';

  /// Racine du serveur, sans `/api/v1`. L'émulateur Android joint la machine hôte par 10.0.2.2.
  static const baseUrl = String.fromEnvironment('API_BASE_URL', defaultValue: 'https://api-staging.i-fret.com');

  /// Développement local seulement : hôte qui remplace celui des liens d'envoi de fichiers.
  /// Le serveur signe ses liens pour `minio:9000`, nom joignable depuis Docker mais pas depuis
  /// le téléphone ; on envoie alors à cet hôte en gardant l'en-tête Host signé.
  /// Exemple : `--dart-define=UPLOAD_HOST=10.0.2.2:9000`.
  static const uploadHost = String.fromEnvironment('UPLOAD_HOST');

  /// Code SMS simulé, pour un serveur local sans compte de service Firebase : le serveur
  /// accepte alors les jetons `fake-phone:<numéro>` et tout code à 6 chiffres passe.
  /// Par défaut, le code est envoyé et vérifié par Firebase Phone Auth.
  static const fakePhoneAuth = bool.fromEnvironment('FAKE_PHONE_AUTH');
}
