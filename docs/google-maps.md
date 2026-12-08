# Google Maps

L'application affiche ses cartes avec le SDK Google Maps (paquet `google_maps_flutter`).
Les itinéraires et la recherche d'adresses passent par le serveur : l'app n'appelle jamais
directement les API Routes ou Geocoding.

## Deux clés, deux usages

| Clé | Où | API autorisées | Restriction |
| --- | --- | --- | --- |
| Clé **client** | `.env` de l'app : `GOOGLE_MAPS_API_KEY` | Maps SDK for Android, Maps SDK for iOS | Applications Android (nom de paquet + SHA-1) et iOS (bundle ID) |
| Clé **serveur** | `.env` de `ifret_backend_v2` | Routes API, Geocoding API | Adresses IP du serveur |

- La clé client est embarquée dans l'application : n'importe qui peut la lire dans l'APK ou l'IPA.
  Il faut donc la restreindre aux SDK de carte et aux applications i-fret, sans autre API.
- La clé serveur ne quitte jamais le serveur. Elle sert à calculer les itinéraires (`routePolyline`)
  et à répondre aux routes `geo/search` et `geo/reverse` appelées par l'app.

À créer dans la console Google Cloud : *API et services → Identifiants → Créer une clé API*, puis
*Restrictions relatives aux applications* et *Restrictions relatives aux API*.

## Clé client dans l'application

Le fichier `.env` à la racine du projet (ignoré par git, modèle dans `.env.example`) contient :

```
GOOGLE_MAPS_API_KEY=AIza...
```

### Android

`android/app/build.gradle.kts` lit `../../.env` à chaque compilation et passe la clé au manifeste
(`manifestPlaceholders["googleMapsApiKey"]`), qui la déclare dans
`com.google.android.geo.API_KEY`. Sans `.env` ou sans clé, la compilation continue avec un
avertissement Gradle, mais la carte reste vide.

Rien d'autre à faire : `flutter run` ou `flutter build apk` prennent la clé en compte.

### iOS

Xcode ne lit pas `.env` : un script le recopie dans `ios/Flutter/Keys.xcconfig` (ignoré par git),
inclus par `Debug.xcconfig` et `Release.xcconfig`.

```
./tool/env_to_xcconfig.sh
```

À lancer une première fois sur le Mac, puis à chaque changement de clé. `Info.plist` reçoit la
valeur dans `GMSApiKey` (`$(GOOGLE_MAPS_API_KEY)`) et `AppDelegate.swift` la transmet au SDK
(`GMSServices.provideAPIKey`) au démarrage. Le SDK Google Maps demande iOS 15 au minimum.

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
(voir `lib/widgets/map.dart`), et les routes `geo/*` sont simulées par `test/api/fake_server.dart`.
