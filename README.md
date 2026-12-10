# ifret

i-fret, un service ILT

## Branches

Branches de travail → `dev` → `staging` → `main`. Tout passe d'abord par `dev` ; `staging` n'accepte que les PR venant de `dev`, et `main` que celles venant de `staging` (contrôle `.github/workflows/branch-flow.yml`).

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Environnements et lancement

L'app parle toujours au serveur (`ifret_backend_v2`) : elle n'a pas de mode démonstration. Ses réglages sont lus au lancement dans le fichier `.env` (jamais commité), copié depuis le modèle commenté `.env.example` et empaqueté dans l'app comme ressource (`flutter_dotenv`) :

```sh
cp .env.example .env          # une fois, obligatoire : sans lui la compilation échoue
flutter run
```

Une option `--dart-define` (ou `--dart-define-from-file=…`) passée à la compilation l'emporte sur `.env`. Comme `.env` est lisible dans l'APK, il ne contient que des réglages publics (adresse du serveur, clés Google Maps restreintes) : jamais de secret serveur.

**Changer d'environnement** : modifier la ligne `ENV` de `.env`, puis relancer l'app (`flutter run` à nouveau) ; un hot reload ou un hot restart ne relit pas le fichier.

| Variable (`.env`) | Rôle |
|---|---|
| `ENV` | `local` (`http://10.0.2.2:3000`, serveur du PC vu depuis l'émulateur Android), `staging` (`https://api-staging.i-fret.com`) ou `prod` (`https://api.i-fret.com`). Une autre valeur arrête l'app au lancement avec un message clair. |
| `API_BASE_URL` | Facultatif. Adresse imposée, sans `/api/v1`, qui remplace celle de `ENV` : `http://<IP du PC>:3000` sur un vrai téléphone, `http://localhost:3000` sur le simulateur iOS ou en web. |
| `UPLOAD_HOST` | Local seulement, facultatif. Remplace l'hôte des liens d'envoi de fichiers, signés pour `minio:9000` ou `localhost:9000` : par exemple `10.0.2.2:9000` ou `<IP du PC>:9000`. |
| `HTTP_LOG`, `HTTP_LOG_MAX_BODY` | Journal des requêtes dans le terminal, actif par défaut en debug et en profile, jamais en release. `HTTP_LOG=false` le coupe ; `HTTP_LOG_MAX_BODY` (4000 par défaut) borne la longueur d'un corps affiché. Voir « Déboguer une requête ». |
| `GOOGLE_MAPS_ANDROID_KEY`, `GOOGLE_MAPS_IOS_KEY` | Clés Google Maps côté client (une par plateforme), utilisées par la carte et les suggestions d'adresses Google Places. Voir [la configuration Maps](docs/google-maps.md) pour les API et restrictions Android/iOS. |

Pas dans `.env` : la configuration Firebase est dans `lib/firebase_options.dart` (générée par `flutterfire configure`, identifiants publics, commitée), et les clés FedaPay et KKiaPay restent sur le serveur.

Serveur local, avec Docker Desktop :

```sh
# dans ifret_backend_v2
docker compose up -d && docker compose --profile app up -d
```

Puis, dans `.env` : `ENV=local` et, pour les envois de fichiers depuis l'émulateur, `UPLOAD_HOST=10.0.2.2:9000`.

Tout passe désormais par le serveur :

- **Compte** : inscription (avec mot de passe), connexion, mot de passe oublié, reprise de session, profil, comptes Mobile Money.
- **Chargeur** : adresses, devis (avec code promo), commande, acompte et solde par Mobile Money (voir « Paiements » plus bas ; solde à distance ou avec le code du transporteur), suivi en direct, ajustements, annulation (avec aperçu de la retenue), reste dû, notation, reçus PDF, réclamations.
- **Transporteur** : dossier (véhicule, pièces, compte de versement, envoi à ILT, suivi de la vérification), passage en ligne (le véhicule validé lui est attribué automatiquement), envoi des positions, offres en direct, étapes de mission (photos, ajustements, QR du solde, code de livraison), notation, gains, relevé et retraits.
- **Commun** : temps réel (Socket.IO), chat de mission et assistance, notifications et push (Firebase Cloud Messaging), signalements avec photos, textes légaux.

### Paiements

FedaPay est l'agrégateur par défaut, KKiaPay reste en secours. Seul le serveur dit qu'un paiement a réussi.

- **Avant de payer**, le chargeur choisit l'opérateur (seulement ceux de `enabledOperators` dans `GET /config`) et saisit le numéro à débiter (`PayerForm`, prérempli avec son compte Mobile Money par défaut). L'écran montre le montant, les frais de paiement estimés (`paymentFeeRate` de `GET /config`, arrondis au franc supérieur) et le total à valider sur le téléphone. Les frais sont à la charge du chargeur, en plus du montant.
- **FedaPay** : `POST /missions/:id/payments` (`Idempotency-Key`) rend un paiement `PROCESSING` sans `widget`. Le serveur a déjà envoyé la demande sur le téléphone du payeur, qui la valide avec son code secret. L'écran d'attente affiche le total facturé par le serveur (`chargedAmount`, dont `customerFee`), puis suit le statut par l'événement `payment:status`, et en secours par `GET /payments/:id` toutes les 4 s.
- **KKiaPay (secours)** : quand le paiement revient avec un `widget` (réglage serveur `payments.gateway = KKIAPAY`), l'app ouvre le widget KKiaPay puis appelle `POST /payments/:id/check`. Voir [docs/kkiapay-sdk.md](docs/kkiapay-sdk.md).

Limite en local : le serveur signe aussi les liens de lecture des fichiers (photos, reçus, textes légaux) pour l'hôte de son `R2_ENDPOINT` (`minio:9000` dans le profil Docker `app`). Ces liens ne s'ouvrent donc pas hors du PC, sur l'émulateur comme sur un téléphone, tant que `UPLOAD_HOST` ne corrige que les envois. Pour tout voir, il faut lancer l'API et le worker sur le PC avec `R2_ENDPOINT=http://<IP du PC>:9000`. La procédure complète est dans [docs/test-telephone.md](docs/test-telephone.md) : clés Firebase et FedaPay sandbox (numéros 64000001 et 66000001, webhook par tunnel), secours KKiaPay, numéro de test +229 01 62 60 13 09 (code 142536), approbation du transporteur dans le back-office, parcours en 8 étapes et cas limites.

## Déboguer une requête

En debug et en profile, chaque échange avec le serveur s'écrit dans le terminal de `flutter run` (et dans logcat) :

```
→ POST http://10.0.2.2:3000/api/v1/shipments/quote  #12  [x-request-id m-3fa9c1-0012]
    authorization: Bearer …a9F3kQ
    x-active-profile: SHIPPER
    { "weightKg": 500, … }
⚠️ ← 422 Unprocessable Entity · 143 ms · POST /api/v1/shipments/quote  #12
    { "error": { "code": "NO_VEHICLE_FOR_LOAD", … } }
⛔ API POST /api/v1/shipments/quote → 422 NO_VEHICLE_FOR_LOAD  [x-request-id m-3fa9c1-0012]
```

| Repère | Sens |
|---|---|
| `→` | requête envoyée : méthode, URL complète, en-têtes, corps |
| `✅ ←` `⚠️ ←` `❌ ←` | réponse 2xx, 4xx, 5xx : statut, durée, corps |
| `⛔ API` | erreur rendue par le serveur : code, message, détails |
| `✖` | pas de réponse : délai dépassé, serveur injoignable, certificat… avec la cause exacte |
| `[WS]` | temps réel : connexion, déconnexion et sa raison, événements reçus, positions envoyées |
| `[SMS]` | vérification Firebase : demande, envoi, code d'erreur Firebase |
| `💥 CRASH` | erreur non rattrapée, avec la pile complète |

Les mots de passe et les jetons sont masqués (`***`, ou les 6 derniers caractères du jeton d'accès).

**Retrouver la requête côté serveur** : l'app envoie un `x-request-id` que le serveur reprend dans ses logs et dans `error.requestId`.

```sh
# dans ifret_backend_v2, en local
docker compose logs api | grep m-3fa9c1-0012
```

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
- **Android** : ajouter les empreintes SHA-1 et SHA-256 de l'app `com.ilt.ifret`. Pour la clé de release, créer le keystore et configurer `android/key.properties` comme décrit ci-dessous, puis lancer `cd android && ./gradlew signingReport`. Ajouter aussi les empreintes de signature de l'app et de la clé d'importation de la Play Console une fois configurées. Sans elles, Firebase refuse l'envoi du SMS.
- **iOS** : envoyer la clé APNs (Paramètres du projet → Cloud Messaging), et ajouter dans `ios/Runner/Info.plist` le schéma d'URL « ID d'application encodé » (`app-1-…-ios-…`, affiché dans les paramètres de l'app iOS) pour la vérification reCAPTCHA de secours.

### Signature Android release

`SHA-6` n'est pas un format d'empreinte standard : Firebase demande SHA-1 et SHA-256. Ces empreintes sont calculées à partir du certificat de signature ; elles ne sont pas les clés du keystore.

Depuis `ifret_proposal`, créer un keystore (conserver le mot de passe choisi en lieu sûr) :

```sh
keytool -genkeypair -v -keystore android/app/upload-keystore.jks \
  -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

Créer `android/key.properties` localement, sans le commiter :

```properties
storePassword=LE_MOT_DE_PASSE_DU_KEYSTORE
keyPassword=LE_MOT_DE_PASSE_DE_L_ALIAS
keyAlias=upload
storeFile=app/upload-keystore.jks
```

Le fichier est ignoré par Git, comme le keystore. Pour afficher les deux empreintes du certificat :

```sh
keytool -list -v -keystore android/app/upload-keystore.jks -alias upload
```

Ou pour voir les empreintes par variante Gradle, y compris `release` :

```sh
cd android && ./gradlew signingReport
```

Ne pas perdre le keystore : une mise à jour Android doit être signée avec la même clé, sauf si la signature est gérée par Google Play App Signing.

Côté serveur (`ifret_backend_v2/.env`, jamais commité) : `FIREBASE_PROJECT_ID=ifret-39a7b`, `FIREBASE_CLIENT_EMAIL` et `FIREBASE_PRIVATE_KEY`, tirés d'une clé de compte de service (Paramètres du projet → Comptes de service → Générer une clé privée). Sans eux, le serveur ne peut pas vérifier les jetons Firebase : l'inscription et le mot de passe oublié échouent. Pour développer sans vrais SMS, utiliser les numéros de test Firebase (par exemple +229 01 62 60 13 09, code 142536).

## Tests

`flutter test` exécute les tests automatiques avec des doublures. Le fichier
`test/api/backend_live_test.dart` est un ancien parcours désactivé : il attend des fournisseurs
simulés au lancement, que le backend n'accepte plus. Il ne valide donc pas la version actuelle.

Pour vérifier Firebase, Maps, les paiements FedaPay sandbox et les parcours complets avec le
serveur local, suivre [le guide de test sur téléphone](docs/test-telephone.md).
