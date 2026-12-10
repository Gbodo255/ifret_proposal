# Paiement KKiaPay dans l'app (secours)

> **Secours seulement.** FedaPay est l'agrégateur par défaut : le serveur envoie lui-même la demande de paiement sur le téléphone du payeur, et le paiement revient sans `widget` (voir la section « Paiements » du README). Ce qui suit ne sert que lorsque le serveur est réglé sur KKiaPay (`payments.gateway = KKIAPAY`) et que le paiement revient avec un `widget`. Le code (`lib/services/kkiapay.dart`) et la dépendance `kkiapay_flutter_sdk` sont gardés pour ce cas.

Paquet retenu : `kkiapay_flutter_sdk` 1.3.4 (widget `KKiaPay`, une WebView qui charge le widget web de KKiaPay).

Ce que le serveur attend (mode WIDGET, `payments.kkiapay_mode`) :

1. `POST /missions/:id/payments` (`Idempotency-Key`) rend `widget { publicKey, sandbox, amount, reference, phone }`.
2. L'app ouvre `KKiaPay(apikey: publicKey, sandbox: sandbox, amount: amount, phone: …, partnerId: reference, data: reference, reason: …, callback: …)`.
   Le SDK transmet bien `partnerId`, `data` et `sandbox` au widget (`Utils.getUrl(SdkData(...))`) ;
   le serveur retrouve la transaction par `partnerId` (`kkiapay-payment.gateway.ts`).
3. Le `callback(Map, BuildContext)` reçoit `{status, transactionId, requestData}` :
   `status` vaut `PAYMENT_SUCCESS`, `PAYMENT_FAILED`, `PAYMENT_CANCELLED` (fermeture) ou `PAYMENT_INIT`.
   Sur succès ou échec, `transactionId` est rempli. Le widget ne se ferme pas seul : l'app fait `Navigator.pop`.
4. L'app appelle `POST /payments/:id/check {transactionId}` (même sans identifiant après une fermeture),
   puis attend le statut du serveur : événement `payment:status`, ou `GET /payments/:id` en secours.
   Le `status` du widget n'est **jamais** une preuve de paiement.

Notes :

- `amount` est hors frais KKiaPay ; les frais s'ajoutent, à la charge du chargeur (`payments.fees_payer = CUSTOMER`) :
  l'écran le dit avant de payer (« frais Mobile Money en sus »).
- `phone` : le serveur donne le format international (+229…) ; le widget accepte les chiffres seuls
  (`22901…`), à retirer du « + » si le pré-remplissage ne se fait pas.
- Dépendances tirées : `webview_flutter` (Android minSdk 24, celui du projet), `stacked`, `url_launcher`.
- Le plugin KKiaPay 1.3.4 fixe `compileSdk` à 34, mais sa dépendance WebView exige 36.
  `android/build.gradle.kts` fixe donc la compilation de ce plugin à API 36 via `finalizeDsl`,
  sans modifier le cache Pub, `minSdk` ni `targetSdk`.
- En test (`inTest`), ne pas ouvrir la WebView : simuler le `callback`.
- Repli si le SDK posait problème : une `WebView` sur `https://widget-v3.kkiapay.me` avec les mêmes paramètres
  en query (voir `Utils.getUrl` du paquet) et un canal JavaScript `SDK_CHANNEL`.
