import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Réglages de connexion au serveur, lus au lancement dans le fichier `.env` (modèle commenté :
/// `.env.example`), embarqué dans l'app comme ressource. Un simple `flutter run` suffit.
///
/// Une option `--dart-define` (ou `--dart-define-from-file=.env`) passée à la compilation
/// l'emporte sur le fichier.
///
/// Pour changer d'environnement, on modifie `ENV` dans `.env` puis on relance l'app (un hot
/// restart ne relit pas le fichier, qui est empaqueté à la compilation).
abstract final class ApiConfig {
  /// Charge `.env` ; à appeler une fois, avant tout réglage. Sans fichier, les valeurs par défaut
  /// et les `--dart-define` s'appliquent.
  static Future<void> load() => dotenv.load(fileName: '.env', isOptional: true);

  /// Valeur d'un réglage : la `--dart-define` si elle est passée, sinon `.env`, sinon [fallback].
  static String value(String key, String define, [String fallback = '']) {
    if (define.isNotEmpty) return define;
    final fromFile = dotenv.isInitialized ? dotenv.maybeGet(key)?.trim() : null;
    return fromFile == null || fromFile.isEmpty ? fallback : fromFile;
  }

  /// Environnement : `local`, `staging` ou `prod`.
  static String get env => value('ENV', const String.fromEnvironment('ENV'), 'local');

  /// Adresse imposée (facultative), qui remplace celle de l'environnement. Exemple : un vrai
  /// téléphone sur le serveur local, `http://<IP du PC>:3000`.
  static String get _baseUrlOverride => value('API_BASE_URL', const String.fromEnvironment('API_BASE_URL'));

  /// Racine du serveur, sans `/api/v1`. En local, l'émulateur Android joint la machine hôte par 10.0.2.2.
  /// Un `ENV` inconnu arrête l'app dès le lancement, plutôt que de viser le mauvais serveur.
  static String get baseUrl {
    final override = _baseUrlOverride;
    if (override.isNotEmpty) return override;
    return switch (env) {
      'local' => 'http://10.0.2.2:3000',
      'staging' => 'https://api-staging.i-fret.com',
      'prod' => 'https://api.i-fret.com',
      final other => throw StateError('ENV inconnu : « $other ». Valeurs possibles dans .env : local, staging ou prod.'),
    };
  }

  /// Développement local seulement : hôte qui remplace celui des liens d'envoi de fichiers.
  /// Le serveur signe ses liens pour `minio:9000`, nom joignable depuis Docker mais pas depuis
  /// le téléphone ; on envoie alors à cet hôte en gardant l'en-tête Host signé.
  /// Exemple, dans `.env` : `UPLOAD_HOST=10.0.2.2:9000`.
  static String get uploadHost => value('UPLOAD_HOST', const String.fromEnvironment('UPLOAD_HOST'));

  /// Clés Google Maps côté client (Google Places).
  static String get googleMapsAndroidKey => value('GOOGLE_MAPS_ANDROID_KEY', const String.fromEnvironment('GOOGLE_MAPS_ANDROID_KEY'));
  static String get googleMapsIosKey => value('GOOGLE_MAPS_IOS_KEY', const String.fromEnvironment('GOOGLE_MAPS_IOS_KEY'));

  /// Journal des requêtes dans le terminal (voir `HttpLog`) : `HTTP_LOG=false` le coupe.
  static bool get httpLog => value('HTTP_LOG', const String.fromEnvironment('HTTP_LOG'), 'true').toLowerCase() != 'false';

  /// Caractères affichés d'un corps dans le journal.
  static int get httpLogMaxBody => int.tryParse(value('HTTP_LOG_MAX_BODY', const String.fromEnvironment('HTTP_LOG_MAX_BODY'))) ?? 4000;
}
