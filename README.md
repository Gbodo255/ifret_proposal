# ifret

i-fret, un service ILT

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Brancher l'app sur le serveur (ifret_backend_v2)

Par défaut, l'app tourne sur ses données de démonstration, en mémoire. Pour la brancher sur le serveur :

```sh
# 1. Lancer le backend local (dans ifret_backend_v2, avec Docker Desktop)
docker compose up -d && docker compose --profile app up -d

# 2. Lancer l'app sur l'émulateur Android
flutter run --dart-define=DATA_SOURCE=api \
  --dart-define=API_BASE_URL=http://10.0.2.2:3000 \
  --dart-define=UPLOAD_HOST=10.0.2.2:9000
```

- `API_BASE_URL` : racine du serveur, sans `/api/v1` (`http://localhost:3000` sur simulateur iOS ou en web).
- `UPLOAD_HOST` : développement local seulement. Le serveur signe les liens d'envoi des pièces pour `minio:9000`, joignable depuis Docker mais pas depuis le téléphone.
- Le code SMS est envoyé et vérifié par Firebase Phone Auth (voir plus bas). Pour un serveur local sans compte de service Firebase, ajouter `--dart-define=FAKE_PHONE_AUTH=true` : tout code à 6 chiffres passe alors.

Ce qui passe par le serveur : inscription (avec mot de passe), connexion, mot de passe oublié, reprise de session, profil, comptes Mobile Money, notifications, adresses, prix des demandes (avec code promo) et dossier transporteur (véhicule, pièces, compte de versement, envoi à ILT, suivi de la vérification).

Ce qui reste simulé, faute d'API côté serveur pour l'instant : courses, recherche de transporteur, missions, paiements, messagerie et versements.

## Firebase (Android et iOS)

L'app utilise le projet Firebase `ifret-39a7b`, avec l'identifiant `com.ilt.ifret` sur Android et iOS. Firebase sert à vérifier le numéro par SMS (Phone Auth) ; la session de l'app reste celle du serveur. Le web n'utilise pas Firebase.

Mise en place, une fois, depuis la racine du projet (CLI Firebase connectée) :

```sh
dart pub global activate flutterfire_cli
flutter pub add firebase_core firebase_auth
flutterfire configure --project=ifret-39a7b --platforms=android,ios \
  --android-package-name=com.ilt.ifret --ios-bundle-id=com.ilt.ifret --yes
```

La commande enregistre les apps `com.ilt.ifret` dans le projet si besoin, puis écrit `lib/firebase_options.dart`, `android/app/google-services.json`, `ios/Runner/GoogleService-Info.plist` et le plugin Gradle `google-services`. Ces fichiers ne contiennent pas de secret : ils se commitent.

Dans la console Firebase :

- **Authentication → Méthode de connexion** : activer **Téléphone**. Ajouter des numéros de test (avec leur code) pour développer sans envoyer de vrais SMS.
- **Android** : ajouter les empreintes SHA-1 et SHA-256 de l'app `com.ilt.ifret`. Celles du poste : `cd android && ./gradlew signingReport`. Celles de la Play Console (signature de l'app et clé d'importation) une fois la clé réinitialisée. Sans elles, Firebase refuse l'envoi du SMS.
- **iOS** : envoyer la clé APNs (Paramètres du projet → Cloud Messaging), et ajouter dans `ios/Runner/Info.plist` le schéma d'URL « ID d'application encodé » (`app-1-…-ios-…`, affiché dans les paramètres de l'app iOS) pour la vérification reCAPTCHA de secours.

Côté serveur (`ifret_backend_v2/.env`, jamais commité) : `FIREBASE_PROJECT_ID=ifret-39a7b`, `FIREBASE_CLIENT_EMAIL` et `FIREBASE_PRIVATE_KEY`, tirés d'une clé de compte de service (Paramètres du projet → Comptes de service → Générer une clé privée). Sans eux, le serveur local n'accepte que les jetons simulés (`FAKE_PHONE_AUTH=true` dans l'app).

Tests contre le serveur réel (sautés par défaut) :

```sh
flutter test test/api/backend_live_test.dart --dart-define=API_LIVE=true \
  --dart-define=API_BASE_URL=http://localhost:3000 --dart-define=UPLOAD_HOST=localhost:9000
```
