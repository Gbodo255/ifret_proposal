# Test manuel sur téléphone Android

Ce document décrit le parcours complet d'une course sur de vrais téléphones, avec le serveur local (`ifret_backend_v2`), le vrai Firebase (SMS et push) et FedaPay en mode sandbox. KKiaPay reste possible en secours (section 7).

Les tests automatiques (`flutter test`) utilisent des doublures ; ils ne remplacent pas ce parcours
manuel avec les services configurés. En sandbox FedaPay, aucun paiement réel ni demande de paiement
sur téléphone n'est effectué.

## 1. Ce qu'il faut

- Le PC et le ou les téléphones sur le **même réseau Wi-Fi**. Relever l'adresse IP du PC sur ce réseau avec `ip -4 addr` (par exemple `192.168.1.20`). Plus bas, on la note `IP_PC`.
- **Deux comptes**, un chargeur et un transporteur, chacun avec son numéro. Le mieux est d'avoir deux téléphones, ou un téléphone et l'émulateur. Avec un seul téléphone, on se déconnecte et on se reconnecte entre les rôles, mais on ne voit plus le temps réel des deux côtés.
- **Firebase**, projet `ifret-39a7b`. Voir la section Firebase du README pour les empreintes SHA de l'app et l'activation de Phone Auth.
  - Numéro de test du chargeur : **+229 01 62 60 13 09**, code **142536**. Il est déclaré dans *Authentication → Méthode de connexion → Téléphone → Numéros de test*.
  - Pour le transporteur, ajouter un **second numéro de test** au même endroit (par exemple `+229 01 62 60 13 10` avec un code à 6 chiffres au choix). Un numéro de test n'envoie pas de SMS.
- **FedaPay sandbox** : un compte marchand FedaPay, en mode test (*sandbox*). La clé secrète (`sk_sandbox_…`) se trouve dans le tableau de bord, rubrique *Développeurs → Clés API* ; le secret du webhook, dans *Développeurs → Webhooks*, une fois l'adresse du webhook déclarée (voir plus bas).
- **KKiaPay sandbox**, seulement pour tester le secours : un compte marchand KKiaPay, en mode test.

## 2. Serveur local

### Clés dans `ifret_backend_v2/.env`

Ce fichier n'est jamais commité.

```sh
# Firebase : clé de compte de service
# (console Firebase → Paramètres du projet → Comptes de service → Générer une clé privée)
FIREBASE_PROJECT_ID=ifret-39a7b
FIREBASE_CLIENT_EMAIL=firebase-adminsdk-…@ifret-39a7b.iam.gserviceaccount.com
FIREBASE_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----\n…\n-----END PRIVATE KEY-----\n"

# FedaPay sandbox (tableau de bord FedaPay, mode test) : agrégateur par défaut
FEDAPAY_SECRET_KEY=sk_sandbox_…
FEDAPAY_WEBHOOK_SECRET=wh_sandbox_…
FEDAPAY_ENV=sandbox

# Google Maps côté serveur : Routes API et Geocoding API
GOOGLE_MAPS_SERVER_KEY=…

# KKiaPay sandbox, facultatif : secours (réglage payments.gateway = KKIAPAY)
KKIAPAY_PUBLIC_KEY=…
KKIAPAY_PRIVATE_KEY=…
KKIAPAY_SECRET=…
KKIAPAY_SANDBOX=true
```

Firebase, Google Maps et FedaPay sont obligatoires pour démarrer l'API et le worker ; il n'y a pas
de fournisseur simulé à l'exécution. KKiaPay est facultatif et indisponible si ses clés manquent.
Vérifier également la configuration du stockage et de l'e-mail dans le modèle `.env.example`.

### Lancement

Il faut lancer l'API et le worker **sur le PC**, pas dans le profil Docker `app`. Le serveur signe les liens des fichiers (photos, reçus PDF, textes légaux) pour l'hôte de `R2_ENDPOINT`. Le téléphone doit donc pouvoir joindre cet hôte : on le remplace par l'IP du PC.

```sh
cd ifret_backend_v2
docker compose up -d                       # PostGIS, Redis, MinIO, Mailpit
npm run db:deploy && npm run build && npm run db:seed
R2_ENDPOINT=http://IP_PC:9000 npm run start:dev          # terminal 1 : API
R2_ENDPOINT=http://IP_PC:9000 npm run start:worker:dev   # terminal 2 : worker
curl http://IP_PC:3000/health              # database, redis et worker à "up"
```

Si le téléphone n'arrive pas à joindre le PC, vérifier le pare-feu du PC : les ports 3000 et 9000 doivent être ouverts sur le réseau local.

### Webhook FedaPay

Avec FedaPay, le serveur crée la transaction. En mode réel, la demande est envoyée au téléphone du
payeur ; en sandbox, les numéros de test ne reçoivent pas de demande. FedaPay prévient ensuite le
serveur par un webhook signé (en-tête `X-FEDAPAY-SIGNATURE`) ; le serveur relit toujours la
transaction chez FedaPay avant d'écrire quoi que ce soit.

FedaPay ne peut pas appeler `localhost`. Pour recevoir le webhook, exposer le port 3000 par un tunnel HTTPS public (cloudflared ou ngrok), puis déclarer `https://<tunnel>/api/v1/webhooks/payments/fedapay` dans le tableau de bord FedaPay (*Développeurs → Webhooks*). Recopier le secret affiché dans `FEDAPAY_WEBHOOK_SECRET`, puis relancer l'API.

Sans webhook, le test reste possible : le worker relit le paiement chez FedaPay toutes les minutes (`payment.verify`), et le paiement se confirme quand même, avec un peu de retard.

### Webhook KKiaPay (secours)

KKiaPay ne peut pas appeler `localhost`. Ce n'est pas bloquant : à la fermeture du widget, l'app appelle `POST /payments/:id/check`, et le serveur relit alors la transaction chez KKiaPay. Le worker la relit aussi de lui-même (`payment.verify`).

Pour tester aussi le webhook, exposer le port 3000 par un tunnel HTTPS (cloudflared ou ngrok). Déclarer ensuite `https://<tunnel>/api/v1/webhooks/payments/kkiapay` dans le tableau de bord KKiaPay, avec le même secret que `KKIAPAY_SECRET`.

### Back-office

Le back-office sert à approuver le dossier du transporteur et à modifier les réglages.

```sh
cd ifret_back_office
# dans .env.local : API_MOCKING=disabled, API_BASE_URL=http://localhost:3000/api/v1
pnpm dev                                   # http://localhost:3001
```

On s'y connecte avec le super admin. S'il n'existe pas encore, lancer `SEED_SUPER_ADMIN_EMAIL=superadmin@example.com npm run db:seed` dans `ifret_backend_v2`. Le lien d'invitation s'affiche. On l'ouvre, on choisit un mot de passe, puis on scanne le QR TOTP.

### Réglages pour un test sur place

Les réglages se modifient dans `/parametres` du back-office (API : `/admin/settings`). Les remettre à leur valeur par défaut après le test.

| Réglage | Défaut | Pendant le test | Pourquoi |
|---|---|---|---|
| `missions.arrival_geofence_m` | 300 | 100000 | Pour arriver au chargement et à destination sans se déplacer |
| `dispatch.search_timeout_minutes` | 30 | 1 | Seulement pour le cas `AWAITING_DECISION` |

## 3. Lancer l'app

Brancher le téléphone en USB, avec le débogage USB activé.

Dans le `.env` de l'application, renseigner `ENV=local`, `API_BASE_URL=http://IP_PC:3000`,
`UPLOAD_HOST=IP_PC:9000` et les clés client `GOOGLE_MAPS_ANDROID_KEY` et `GOOGLE_MAPS_IOS_KEY`.

```sh
flutter devices
flutter run -d <téléphone> --dart-define-from-file=.env
```

- `API_BASE_URL` : racine du serveur, sans `/api/v1`.
- `UPLOAD_HOST` : hôte qui remplace celui des liens d'envoi de fichiers. Avec `R2_ENDPOINT=http://IP_PC:9000`, il est redondant mais sans risque. Il devient indispensable si le serveur signe ses liens pour `minio:9000` ou `localhost:9000`.
- Le code est vérifié par Firebase ; utiliser les numéros de test configurés dans sa console.
- Sur Android 13 et plus, accepter les notifications au premier lancement.

## 4. Parcours complet

Le téléphone A est celui du chargeur, le téléphone B celui du transporteur.

1. **Connexion du chargeur (A).** Créer un compte chargeur. Saisir le numéro sous la forme **01 62 60 13 09** (l'app ajoute +229), puis le code **142536**. Choisir un mot de passe et accepter les conditions. *Attendu :* l'accueil du chargeur s'affiche, et `GET /me` répond dans les journaux de l'API.
2. **Devis, commande et acompte (A).** Choisir le départ et l'arrivée dans Cotonou, la marchandise, le poids et les options. Le prix s'affiche, puis on commande : la course passe en `PENDING_DEPOSIT`. Sur l'écran de l'acompte, vérifier le montant, les frais de paiement estimés et le total. Choisir l'opérateur et saisir un numéro de test FedaPay (voir la section 6), puis payer. *Attendu :* l'écran d'attente annonce « Une demande de paiement de … a été envoyée au +229 … », avec le total facturé par le serveur (`chargedAmount`). Avec le numéro qui réussit, la course passe en recherche (`SEARCHING`) et la notification `payment:status` est reçue.
3. **Transporteur (B).** Créer un compte transporteur avec le second numéro de test. Déclarer un véhicule de la catégorie proposée par le devis, ou plus grande, ajouter les pièces (photos prises sur place) et le compte de versement, puis envoyer le dossier. Dans le back-office, ouvrir `/validations`, prendre le dossier, approuver chaque pièce, puis le dossier. *Attendu :* le dossier apparaît comme validé dans l'app. Au retour sur l'accueil, l'app attribue le véhicule validé au transporteur, et le message « Aucun véhicule validé ne t'est attribué » disparaît. Passer en ligne : l'offre de la course de l'étape 2 arrive (`dispatch:request`). L'accepter.
4. **Suivi en direct (A).** *Attendu :* la course passe en `TO_PICKUP`, la fiche du transporteur s'affiche, et le camion bouge sur la carte au rythme des positions de B. Ouvrir le chat de la course et échanger un message dans chaque sens, éventuellement avec une photo.
5. **Chargement (B).** Toucher « Je suis arrivé » au chargement. Si l'erreur `NOT_AT_LOCATION` apparaît, voir le réglage de géorepérage. Prendre au moins 2 photos du chargement. Déclarer un ajustement (attente ou manutention, avec une photo). Le chargeur (A) l'accepte. Partir : la course passe en `IN_TRANSIT`. *Attendu :* le chargeur voit le code de livraison à 4 chiffres.
6. **Destination (B).** Toucher « Je suis arrivé » à destination, puis afficher le QR du solde. Le chargeur (A) le scanne, ou saisit le code court, choisit l'opérateur et le numéro à débiter, puis paie le solde (`BALANCE_PAID`). B saisit le code de livraison : la course passe en `DELIVERED`.
7. **Clôture.** Chacun note l'autre. Le chargeur ouvre le reçu PDF : le lien s'ouvre dans le navigateur du téléphone. Le transporteur voit ses gains. Une fois le délai `settlements.hold_minutes` écoulé, il demande un retrait. *Attendu :* le retrait apparaît dans `/reversements` du back-office.
8. **Push en arrière-plan.** Mettre l'app en arrière-plan, ou verrouiller le téléphone, sur A puis sur B. Depuis l'autre téléphone ou le back-office, déclencher un événement : message de chat, réponse de l'assistance, nouvelle offre ou changement de statut. *Attendu :* la notification push arrive, et la toucher ouvre le bon écran.

## 5. Cas limites

- **Annulation gratuite, puis payante.** Annuler une course avant l'acceptation : l'aperçu indique « gratuit », et l'acompte payé est remboursé en entier. Commander une autre course, la faire accepter par B, puis l'annuler : l'aperçu affiche la retenue (`cancellation.retention_rates`) et le montant remboursé.
- **`AWAITING_DECISION`.** Mettre `dispatch.search_timeout_minutes` à 1 et laisser B hors ligne. Commander et payer l'acompte. Au bout d'une minute, le chargeur voit que l'équipe cherche une solution. Dans le back-office (`/courses/[id]`), relancer la recherche, attribuer la course ou l'annuler.
- **Montant dû.** Laisser une course avec un reste à payer, par exemple un ajustement accepté après le paiement du solde, ou une décision de litige. *Attendu :* toute nouvelle commande est refusée (`OUTSTANDING_BALANCE`) tant que le reste n'est pas payé, et l'app propose de le payer.
- **Code de livraison faux trois fois.** *Attendu :* il reste 2 essais, puis 1, puis la livraison est bloquée (`DELIVERY_CODE_LOCKED`) et le back-office reçoit une alerte. La suite de la course est gérée par l'équipe.
- **Coupure réseau.** Passer le téléphone du transporteur en mode avion pendant une course, puis le reconnecter. *Attendu :* les positions accumulées partent par `POST /driver/locations`, le socket se reconnecte, et les deux écrans se rechargent. Faire le même test sur le téléphone du chargeur : le suivi reprend sans relancer l'app.

## 6. Numéros de test FedaPay

En sandbox, FedaPay accepte deux numéros, **64000001** et **66000001** : le paiement réussit. Tous les autres numéros échouent. Aucun argent réel n'est débité, et aucun SMS ni demande n'arrive sur un vrai téléphone.

Dans l'app, le numéro se saisit au format à 10 chiffres (par exemple **01 64 00 00 01**) ; c'est l'adaptateur FedaPay du serveur qui le transmet à FedaPay au format attendu par la sandbox.

Les tester tous les deux :

- avec un numéro qui réussit, la course passe en `SEARCHING` ;
- avec un autre numéro, l'app affiche « Paiement refusé » et propose de réessayer ou de changer de moyen de paiement (retour au formulaire). Le nouvel essai crée un nouveau paiement : la clé d'idempotence change à chaque essai.

## 7. Secours KKiaPay

Le serveur passe à KKiaPay quand le réglage `payments.gateway` vaut `KKIAPAY` (back-office). Le paiement revient alors avec un `widget` : l'app ouvre le widget KKiaPay comme avant (voir [kkiapay-sdk.md](kkiapay-sdk.md)), et ses frais s'ajoutent de son côté.

Ni le SDK Flutter (`kkiapay_flutter_sdk` 1.3.4, dans `~/.pub-cache`) ni sa documentation ne donnent de numéros de test. On les prend dans le tableau de bord KKiaPay en mode sandbox, ou dans la documentation développeur de KKiaPay (rubrique sur les tests en sandbox). Il y a un numéro qui réussit et un numéro qui échoue pour chaque opérateur (MTN, Moov). En sandbox, aucun argent réel n'est débité.

Avec le numéro qui réussit, la course passe en `SEARCHING` ; avec celui qui échoue, l'app affiche l'échec et propose de réessayer.
