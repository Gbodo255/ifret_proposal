part of 'store.dart';

// Ce que l'app demande au serveur (mode `DATA_SOURCE=api`). En démonstration, ces méthodes
// gardent le comportement en mémoire, pour que les écrans n'aient qu'un seul chemin.

const _months = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];

/// Pièces dont le serveur exige la date d'expiration.
const expiringDocuments = {'DRIVING_LICENSE', 'INSURANCE', 'TECHNICAL_INSPECTION', 'ANATT_AUTHORIZATION'};

/// Pièces rattachées au véhicule ; les autres sont personnelles.
const vehicleDocuments = {'VEHICLE_REGISTRATION', 'INSURANCE', 'TECHNICAL_INSPECTION', 'ANATT_AUTHORIZATION', 'VEHICLE_PHOTO'};

extension AppStoreApi on AppStore {
  Backend get _api => api!;

  String _purpose(Role r) => r == Role.chargeur ? 'PAYMENT' : 'PAYOUT';

  // ───────────── Session ─────────────

  /// Écran d'arrivée une fois connecté, selon le compte et l'état du dossier.
  String get homeRoute {
    if (role == Role.chargeur) return R.c;
    return switch (carrierStatus) {
      'ACTIVE' || null => R.t,
      'PENDING_VERIFICATION' || 'REJECTED' || 'SUSPENDED' => R.tAttente,
      _ => vehicleId == null ? R.tVehicule : R.tDossier, // DRAFT, CHANGES_REQUESTED
    };
  }

  /// Au lancement : reprend la session enregistrée et rend l'écran d'arrivée, ou nul.
  /// Seule une session refusée par le serveur est effacée : sans réseau ou serveur en panne, elle
  /// est gardée pour le prochain lancement ; un rechargement incomplet n'empêche pas d'entrer.
  Future<String?> restoreSession() async {
    if (!live || !await _api.client.restore()) return null;
    try {
      _applyMe(await _api.me());
    } on ApiException catch (e) {
      if (_sessionRefused(e)) await _api.client.clearTokens();
      return null;
    }
    try {
      await refresh();
    } on ApiException catch (e) {
      if (_sessionRefused(e)) {
        await _api.client.clearTokens();
        update(_clearAccount);
        return null;
      }
      // Le reste se recharge à l'ouverture des écrans et à la reconnexion du temps réel.
    }
    _startSession();
    return homeRoute;
  }

  /// La session n'est plus valable : jetons déjà effacés par un renouvellement refusé, ou
  /// compte refusé (403, ex. ACCOUNT_SUSPENDED). Un 401 seul peut venir d'un renouvellement
  /// impossible faute de réseau : les jetons sont alors gardés.
  bool _sessionRefused(ApiException e) => !_api.client.signedIn || e.status == 403;

  /// Envoie le code SMS au numéro. [resend] : nouveau code au même numéro.
  Future<void> sendPhoneCode(String digits, {bool resend = false}) => phoneAuth.sendCode(intlPhone(digits), resend: resend);

  /// Vérifie le code SMS auprès de Firebase, puis le numéro auprès du serveur.
  /// [purpose] : REGISTER ou RESET_PASSWORD.
  Future<PhoneVerification> verifyPhone(String digits, String code, String purpose) async {
    final phone = intlPhone(digits);
    return _api.verifyPhone(await phoneAuth.confirm(phone, code), purpose);
  }

  Future<String> register({
    required Role as,
    required String phoneToken,
    required String firstName,
    required String lastName,
    String email = '',
    String company = '',
    required String password,
  }) async {
    _applyMe(await _api.register(
      phoneVerificationToken: phoneToken,
      carrier: as == Role.transporteur,
      firstName: firstName.trim(),
      lastName: lastName.trim(),
      email: email,
      companyName: as == Role.chargeur ? company : null,
      password: password,
    ));
    await refresh();
    _startSession();
    return homeRoute;
  }

  Future<String> login(String digits, String password) async {
    _applyMe(await _api.login(intlPhone(digits), password));
    await refresh();
    _startSession();
    return homeRoute;
  }

  Future<void> resetPassword(String phoneToken, String password) => _api.resetPassword(phoneToken, password);

  /// Suppression définitive du compte, confirmée par le mot de passe.
  Future<void> deleteMyAccount(String password) async {
    if (!live) return;
    await _api.deleteMe(password);
    update(_clearAccount);
  }

  Future<void> signOut() async {
    if (!live) return;
    await _commsSignOut();
    await _api.logout();
    update(_clearAccount);
  }

  void _applyMe(MeDto me) => update(() {
        role = me.isCarrier ? Role.transporteur : Role.chargeur;
        profileOf(role)
          ..name = '${me.firstName} ${me.lastName}'.trim()
          ..phone = localPhone(me.phone)
          ..email = me.email ?? ''
          ..company = me.companyName ?? '';
        carrierStatus = me.carrierStatus;
        comms.userId = me.id;
      });

  /// Recharge ce que le serveur connaît du compte connecté.
  Future<void> refresh() async {
    if (!live) return;
    await Future.wait([
      _loadCatalog(),
      loadNotifications(),
      _loadAccounts(role),
      if (role == Role.chargeur) _loadAddresses() else loadCarrier(),
      _refreshComms(),
    ]);
    if (role == Role.chargeur) {
      await _refreshShipper();
    } else if (carrierStatus == 'ACTIVE') {
      await _refreshCarrier();
    }
  }

  /// Session ouverte : connexion au temps réel et abonnements de chaque domaine.
  /// Après une coupure, la reconnexion recharge tout, des événements ayant pu être manqués.
  void _startSession() {
    final rt = realtime;
    if (rt == null) return;
    _stopListening();
    var first = true;
    _subscriptions.addAll([
      rt.connectedChanges.listen((connected) {
        if (!connected) return;
        if (first) {
          first = false;
        } else {
          refresh().catchError((Object _) {});
        }
      }),
      ..._commsListeners(rt),
      if (role == Role.chargeur) ..._shipperListeners(rt) else ..._carrierListeners(rt),
    ]);
    rt.connect();
  }

  Future<void> _loadCatalog() async {
    await _loadConfig();
    if (vehicleCategories.isNotEmpty && goodsCategories.isNotEmpty) return;
    final (vehicles, goods) = (await _api.vehicleCategories(), await _api.goodsCategories());
    update(() {
      vehicleCategories = vehicles;
      goodsCategories = goods;
    });
  }

  /// Opérateurs actifs et taux des frais de paiement. Sans réponse, les valeurs par défaut restent :
  /// le serveur recalcule de toute façon le montant facturé.
  Future<void> _loadConfig() async {
    try {
      final config = await _api.appConfig();
      update(() {
        final operators = config.enabledOperators.where(mobileMoney.containsKey).toList();
        if (operators.isNotEmpty) enabledOperators = operators;
        paymentFeeRate = config.paymentFeeRate;
      });
    } on ApiException {
      // Réglages indisponibles : estimation par défaut, tous les opérateurs.
    }
  }

  // ───────────── Compte ─────────────

  /// [name] : « Prénom Nom » ; le premier mot est le prénom.
  Future<void> saveProfile(Role r, {required String name, required String phone, required String email, required String company}) async {
    if (!live) {
      return update(() {
        profileOf(r)
          ..name = name.trim()
          ..phone = phone
          ..email = email.trim()
          ..company = company.trim();
      });
    }
    final parts = name.trim().split(RegExp(r'\s+'));
    _applyMe(await _api.updateMe(
      firstName: parts.first,
      lastName: parts.skip(1).join(' '),
      email: email,
      companyName: r == Role.chargeur ? company : null,
    ));
  }

  Future<void> _loadAccounts(Role r) async {
    final accounts = await _api.moneyAccounts(_purpose(r));
    update(() => accountsOf(r)
      ..clear()
      ..addAll([for (final a in accounts) MoneyAccount(a.operator.toLowerCase(), localPhone(a.phone), isDefault: a.isDefault, id: a.id)]));
  }

  /// Ajoute ([account] nul) ou modifie un compte Mobile Money.
  Future<void> saveAccount(Role r, MoneyAccount? account, String operator, String phone) async {
    final accounts = accountsOf(r);
    if (!live) {
      return update(() {
        if (account == null) {
          accounts.add(MoneyAccount(operator, phone, isDefault: accounts.isEmpty));
        } else {
          account
            ..operator = operator
            ..phone = phone;
        }
      });
    }
    if (account?.id == null) {
      await _api.addMoneyAccount(_purpose(r), operator.toUpperCase(), intlPhone(phone), isDefault: accounts.isEmpty);
    } else {
      await _api.updateMoneyAccount(account!.id!, operator: operator.toUpperCase(), phone: intlPhone(phone));
    }
    await _loadAccounts(r);
  }

  Future<void> setDefaultAccount(Role r, MoneyAccount account) async {
    if (live && account.id != null) {
      await _api.updateMoneyAccount(account.id!, isDefault: true);
      return _loadAccounts(r);
    }
    update(() {
      for (final other in accountsOf(r)) {
        other.isDefault = other == account;
      }
    });
  }

  Future<void> removeAccount(Role r, MoneyAccount account) async {
    if (live && account.id != null) {
      await _api.deleteMoneyAccount(account.id!);
      return _loadAccounts(r);
    }
    final accounts = accountsOf(r);
    update(() {
      accounts.remove(account);
      if (account.isDefault && accounts.isNotEmpty) accounts.first.isDefault = true;
    });
  }

  // ───────────── Notifications ─────────────

  /// Notifications du serveur, avec l'icône et l'écran de chaque événement (`notifTarget`)
  /// et le compteur de non-lues (`meta.unread`).
  Future<void> loadNotifications() async {
    if (!live) return;
    _applyNotifications(await _api.notificationsPage());
  }

  /// Marque lues [notifs], ou toutes celles du rôle.
  Future<void> markRead(Role r, [List<Notif>? notifs]) async {
    final targets = (notifs ?? notifsOf(r)).where((n) => n.unread).toList();
    if (targets.isEmpty) return;
    update(() {
      for (final n in targets) {
        n.unread = false;
      }
      final count = comms.unreadNotifications;
      if (count != null) comms.unreadNotifications = notifs == null ? 0 : (count - targets.length).clamp(0, count);
    });
    if (!live) return;
    try {
      await _api.markNotificationsRead(notifs == null ? null : [for (final n in targets) ?n.id]);
    } on ApiException {
      // Sans réseau : la notification reste lue ici, le serveur sera à jour au prochain chargement.
    }
  }

  // ───────────── Chargeur : adresses et prix ─────────────

  Future<void> _loadAddresses() async {
    final items = await _api.addresses();
    update(() => addresses
      ..clear()
      ..addAll([
        for (final a in items)
          SavedAddress(
            a.label,
            Place(a.label, a.address, a.location.lat, a.location.lng),
            a.kind == 'PICKUP' ? AddressKind.pickup : AddressKind.dropoff,
            contact: a.contactName ?? '',
            isDefault: a.isDefault,
            id: a.id,
          ),
      ]));
  }

  /// Ajoute ([existing] nul) ou modifie une adresse. Une seule adresse par défaut pour chaque usage.
  Future<void> saveAddress(SavedAddress? existing, {required String label, required Place place, required AddressKind kind, required String contact, required bool isDefault}) async {
    if (!live) {
      return update(() {
        if (isDefault) {
          for (final a in addresses.where((a) => a.kind == kind)) {
            a.isDefault = false;
          }
        }
        if (existing == null) {
          addresses.add(SavedAddress(label, place, kind, contact: contact, isDefault: isDefault));
        } else {
          existing
            ..label = label
            ..place = place
            ..kind = kind
            ..contact = contact
            ..isDefault = isDefault;
        }
      });
    }
    final apiKind = kind == AddressKind.pickup ? 'PICKUP' : 'DROPOFF';
    final text = place.detail.isEmpty ? place.name : place.detail;
    final location = LatLng(place.lat, place.lng);
    if (existing?.id == null) {
      await _api.addAddress(label: label, kind: apiKind, address: text, location: location, contactName: contact.isEmpty ? null : contact, isDefault: isDefault);
    } else {
      await _api.updateAddress(existing!.id!, label: label, kind: apiKind, address: text, location: location, contactName: contact, isDefault: isDefault);
    }
    await _loadAddresses();
  }

  Future<void> deleteAddress(SavedAddress address) async {
    if (live && address.id != null) {
      await _api.deleteAddress(address.id!);
      return _loadAddresses();
    }
    update(() => addresses.remove(address));
  }

  /// Fait chiffrer la demande par le serveur, avec le code promo s'il y en a un.
  /// En démonstration, le prix reste calculé sur place.
  Future<void> priceDraft({String? promoCode}) async {
    if (!live) return;
    // Demande rechiffrée depuis l'écran (modifiée) : la course déjà créée ne lui correspond plus.
    draft.missionId = null;
    await _priceDraft(promoCode: promoCode);
  }

  Future<void> _priceDraft({String? promoCode}) async {
    await _loadCatalog();
    final d = draft;
    final goods = goodsCategories.where((g) => g.code == goodsCodes[d.category]).firstOrNull;
    final category = vehicleCategories.where((c) => c.code == d.vehicle.code).firstOrNull;
    if (goods == null) throw const ApiException(0, 'PRICING_NOT_AVAILABLE', 'Unknown goods category.');
    final quote = await _api.quote(
      pickup: LatLng(d.pickup.lat, d.pickup.lng),
      dropoff: LatLng(d.to.lat, d.to.lng),
      goodsCategoryId: goods.id,
      byWeight: d.byWeight,
      kg: d.kg,
      m3: d.m3,
      parcels: d.parcels,
      fragile: d.fragile,
      handling: d.handling,
      scheduledAt: d.scheduled,
      vehicleCategoryId: category?.id,
      promoCode: promoCode ?? d.promoCode,
    );
    update(() {
      d
        ..quote = quote
        ..promoCode = quote.promoCode ?? '';
    });
  }

  // ───────────── Transporteur : dossier ─────────────

  /// Pièces demandées par ILT, dans l'ordre de l'écran. L'autorisation ANaTT ne concerne
  /// que les gros porteurs.
  List<String> get requiredDocuments => [
        'ID_CARD',
        'DRIVING_LICENSE',
        'SELFIE',
        'VEHICLE_REGISTRATION',
        'INSURANCE',
        'TECHNICAL_INSPECTION',
        if (vehicleCategories.where((c) => c.code == vehicle.code).firstOrNull?.requiresAnatt ?? vehicle.index >= Vehicle.truck.index) 'ANATT_AUTHORIZATION',
      ];

  int get documentsDone => requiredDocuments.where(documents.contains).length;

  Future<void> loadCarrier() async {
    if (!live) return;
    final profile = await _api.carrierProfile();
    final vehicles = (await _api.vehicles()).where((v) => v.status != 'RETIRED').toList();
    final current = vehicles.firstOrNull;
    final docs = [
      ...await _api.carrierDocuments(),
      if (current != null) ...await _api.vehicleDocuments(current.id),
    ];
    update(() {
      carrierStatus = profile.status;
      verificationReason = profile.decisionReason;
      verificationHours = profile.verificationTargetHours;
      vehicleId = current?.id;
      if (current != null) {
        vehicle = Vehicle.ofCode(current.categoryCode) ?? vehicle;
        plate = current.plateNumber;
        capacity = '${(current.payloadKg / 1000).round()}';
      }
      documents.clear();
      rejectedDocuments.clear();
      for (final d in docs) {
        if (d.status == 'PENDING' || d.status == 'APPROVED') documents.add(d.type);
        if (d.status == 'REJECTED' && !documents.contains(d.type)) rejectedDocuments[d.type] = d.rejectionReason ?? 'OTHER';
      }
      // Photo déjà sur le serveur : on la montre sans fichier local.
      if (documents.contains('VEHICLE_PHOTO') && vehiclePhotos.isEmpty) {
        vehiclePhotos.add('demo');
        _sentPhotos.add('demo');
      }
    });
  }

  /// Crée ou met à jour le véhicule, puis envoie sa première photo pas encore envoyée.
  Future<void> saveVehicle() async {
    if (!live) return;
    await _loadCatalog();
    final category = vehicleCategories.firstWhere((c) => c.code == vehicle.code);
    final payloadKg = (int.tryParse(capacity) ?? 0) * 1000;
    final saved = vehicleId == null
        ? await _api.addVehicle(category.id, plate.trim(), payloadKg)
        : await _api.updateVehicle(vehicleId!, category.id, plate.trim(), payloadKg);
    update(() => vehicleId = saved.id);
    final photo = vehiclePhotos.where((p) => !_sentPhotos.contains(p)).firstOrNull;
    if (photo != null) {
      await _upload('VEHICLE_PHOTO', photo);
      _sentPhotos.add(photo);
    }
  }

  /// Envoie une pièce du dossier. [expiresAt] (AAAA-MM-JJ) est exigé pour [expiringDocuments].
  Future<void> addDocument(String type, String path, {String? expiresAt}) async {
    if (live) await _upload(type, path, expiresAt: expiresAt);
    update(() {
      documents.add(type);
      rejectedDocuments.remove(type);
    });
  }

  Future<void> _upload(String type, String path, {String? expiresAt}) async {
    final bytes = await XFile(path).readAsBytes();
    final mime = path.toLowerCase().endsWith('.png') ? 'image/png' : (path.toLowerCase().endsWith('.pdf') ? 'application/pdf' : 'image/jpeg');
    await _api.addDocument(type, bytes, mime, vehicleId: vehicleDocuments.contains(type) ? vehicleId : null, expiresAt: expiresAt);
    if (type == 'VEHICLE_PHOTO') documents.add(type);
  }

  /// Envoie le dossier à ILT, avec le compte de versement par défaut.
  Future<void> submitDossier() async {
    if (!live) return;
    final payout = accountsOf(Role.transporteur).where((a) => a.isDefault).firstOrNull ?? accountsOf(Role.transporteur).firstOrNull;
    if (payout?.id != null) await _api.setPayoutAccount(payout!.id!);
    final profile = await _api.submitCarrier();
    update(() => carrierStatus = profile.status);
  }
}

extension on AppStore {
  void _stopListening() {
    for (final s in _subscriptions) {
      s.cancel();
    }
    _subscriptions.clear();
  }

  /// Oublie le compte : en mode serveur, rien de la démonstration ne doit apparaître comme à soi.
  void _clearAccount() {
    _stopListening();
    realtime?.disconnect();
    courses.clear();
    conversations.clear();
    payouts.clear();
    mission = MissionStep.offered;
    online = false;
    shipperRating = null;
    shipping.clear();
    driving.clear();
    comms.clear();
    for (final p in [chargeur, transporteur]) {
      p
        ..name = ''
        ..phone = ''
        ..email = ''
        ..company = '';
    }
    addresses.clear();
    for (final r in Role.values) {
      accountsOf(r).clear();
      notifsOf(r).clear();
    }
    documents.clear();
    rejectedDocuments.clear();
    vehiclePhotos.clear();
    _sentPhotos.clear();
    plate = '';
    capacity = '';
    carrierStatus = null;
    verificationReason = null;
    vehicleId = null;
    draft = Draft(dropoff: null);
  }
}
