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
- Le code SMS est simulé : le serveur local accepte n'importe quel code à 6 chiffres tant que Firebase Phone Auth n'est pas configuré.

Ce qui passe par le serveur : inscription (avec mot de passe), connexion, mot de passe oublié, reprise de session, profil, comptes Mobile Money, notifications, adresses, prix des demandes (avec code promo) et dossier transporteur (véhicule, pièces, compte de versement, envoi à ILT, suivi de la vérification).

Ce qui reste simulé, faute d'API côté serveur pour l'instant : courses, recherche de transporteur, missions, paiements, messagerie et versements.

Tests contre le serveur réel (sautés par défaut) :

```sh
flutter test test/api/backend_live_test.dart --dart-define=API_LIVE=true \
  --dart-define=API_BASE_URL=http://localhost:3000 --dart-define=UPLOAD_HOST=localhost:9000
```
