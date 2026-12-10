# Google Maps

L'application affiche ses cartes avec le SDK Google Maps (paquet `google_maps_flutter`).
Les itinéraires et le géocodage inverse passent par le serveur. Sur Android et iOS,
les suggestions d'adresses utilisent directement les SDK natifs Google Places ; sur les
autres plateformes, elles continuent à utiliser `geo/search` sur le serveur.

Dans le choix du chargement ou de la livraison, les suggestions apparaissent dès trois
caractères, après une pause de 350 ms. Les adresses enregistrées sont proposées en premier,
puis les suggestions Google Places. Toucher une suggestion récupère ses coordonnées et centre
la carte ; « Confirmer ce lieu » valide sa position. Les réponses devenues obsolètes sont
ignorées et une panne du service est affichée distinctement d'une recherche sans résultat.
La recherche reste limitée au Bénin. La route `geo/search` n'est pas supprimée.

À l'étape « Trajet », le mobile appelle `POST /maps/route` avec les deux coordonnées.
Le serveur renvoie le tracé routier, la distance et la durée ; les deux points doivent être
dans les zones desservies. Tant que le calcul échoue ou que le tracé est invalide, l'erreur
est affichée et la suite est bloquée : aucune ligne droite ni distance locale ne remplace le
trajet. Un changement d'adresse relance le calcul. Le devis ultérieur utilise aussi l'itinéraire
calculé par le serveur.

## Deux clés, deux usages

| Clé | Où | API autorisées | Restriction |
| --- | --- | --- | --- |
| Clé **client Android** | `.env` de l'app : `GOOGLE_MAPS_ANDROID_KEY` | Maps SDK for Android, Places API (New) | Application Android (nom de paquet + SHA-1) |
| Clé **client iOS** | `.env` de l'app : `GOOGLE_MAPS_IOS_KEY` | Maps SDK for iOS, Places API (New) | Application iOS (bundle ID) |
| Clé **serveur** | `.env` de `ifret_backend_v2` | Routes API, Geocoding API | Adresses IP du serveur |

- La clé client est embarquée dans l'application : n'importe qui peut la lire dans l'APK ou l'IPA.
  Il faut donc la restreindre aux API nécessaires et à l'application i-fret. Utiliser des
  clés distinctes pour Android et iOS, chaque clé ayant un seul type de restriction d'application.
- La clé serveur ne quitte jamais le serveur. Elle sert à calculer les itinéraires (`routePolyline`)
  et à répondre aux routes `geo/search` et `geo/reverse`.

Activer **Places API (New)** et la facturation dans le projet Google Cloud de chaque clé client,
puis autoriser cette API dans les restrictions de la clé. Places génère des coûts selon l'usage :
configurer des quotas et des alertes de budget. Les empreintes ajoutées à Firebase ne modifient
pas automatiquement les restrictions des clés Google Maps dans Google Cloud.

À créer dans la console Google Cloud : *API et services → Identifiants → Créer une clé API*, puis
*Restrictions relatives aux applications* et *Restrictions relatives aux API*.

## Clé client dans l'application

Le fichier `.env` à la racine du projet (ignoré par git, modèle dans `.env.example`) contient :

```
GOOGLE_MAPS_ANDROID_KEY=VOTRE_CLE_ANDROID
GOOGLE_MAPS_IOS_KEY=VOTRE_CLE_IOS
```

Les mêmes clés servent en staging et en production. Elles doivent
aussi être transmises à Dart pour les suggestions, avec `--dart-define-from-file=.env` :

```
flutter run --dart-define-from-file=.env
flutter build apk --dart-define-from-file=.env
```

Sans cette option, la carte native peut fonctionner, mais la recherche Places affiche une erreur.

### Android

`android/app/build.gradle.kts` lit `../../.env` à chaque compilation et passe la clé au manifeste
(`manifestPlaceholders["googleMapsApiKey"]`), qui la déclare dans
`com.google.android.geo.API_KEY`. Sans `.env` ou sans clé, la compilation continue avec un
avertissement Gradle, mais la carte reste vide.

Le script Gradle lit `GOOGLE_MAPS_ANDROID_KEY`. Ajouter les empreintes des certificats debug et release dans ses
restrictions d'application.

### iOS

Xcode ne lit pas `.env` : un script le recopie dans `ios/Flutter/Keys.xcconfig` (ignoré par git),
inclus par `Debug.xcconfig` et `Release.xcconfig`.

```
./tool/env_to_xcconfig.sh
```

À lancer une première fois sur le Mac, puis à chaque changement de clé. `Info.plist` reçoit la
valeur dans `GMSApiKey` (`$(GOOGLE_MAPS_IOS_KEY)`) et `AppDelegate.swift` la transmet au SDK
(`GMSServices.provideAPIKey`) au démarrage. Le script lit `GOOGLE_MAPS_IOS_KEY`, puis lancer
`flutter run --dart-define-from-file=.env`. Le SDK Places utilisé demande iOS 16 au minimum.

## Empreintes SHA-1 (restriction Android)

La restriction Android de la clé client demande le nom de paquet `com.ilt.ifret` et l'empreinte
SHA-1 de chaque certificat qui signe l'application. Ajouter les deux.

**Debug** (certificat de développement de la machine) :

```
keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android -keypass android
```

ou, depuis `android/` : `./gradlew signingReport` (variante `debug`).

**Release** (keystore de publication) :

```
keytool -list -v -keystore <chemin/vers/upload-keystore.jks> -alias <alias>
```

Si l'application est publiée sur le Play Store avec la signature d'application Google Play,
ajouter aussi l'empreinte SHA-1 affichée dans la Play Console
(*Tester et publier → Configuration → Intégrité de l'application → Signature d'application*).

Chaque développeur ayant son propre `debug.keystore`, chacun doit faire ajouter son empreinte
debug à la clé (ou utiliser une clé de développement séparée).

## Tests

Les tests (`flutter test`) n'ont pas de vue native : la carte y est remplacée par un fond neutre
et les suggestions Places sont simulées. Les routes `geo/*` restent simulées par
`test/api/fake_server.dart`. Vérifier aussi les suggestions sur un appareil Android et un
appareil iOS avec des clés correctement configurées.
