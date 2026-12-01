part of 'store.dart';

// Chargeur, mode serveur (lots 6 à 9) : commande d'une course, paiements (acompte, solde,
// reste dû), recherche, suivi en direct, ajustements, annulation, reçus, notation, réclamation.
// Les écrans gardent un seul chemin : en démonstration, les méthodes gardent le comportement en mémoire.

/// Statuts d'une course en cours, pour la charger quelle que soit son ancienneté.
const _ongoingStatuses = [
  MissionStatus.pendingDeposit,
  MissionStatus.searching,
  MissionStatus.awaitingDecision,
  MissionStatus.accepted,
  MissionStatus.toPickup,
  MissionStatus.atPickup,
  MissionStatus.inTransit,
  MissionStatus.atDestination,
  MissionStatus.balancePaid,
];

/// Motifs d'annulation du chargeur, dans l'ordre de [shipperCancelReasons].
const shipperCancelLabels = ['Changement de date', 'Attente trop longue', 'Erreur dans la demande', 'Autre solution trouvée', 'Autre'];

/// Raisons d'une note du chargeur, dans l'ordre de [shipperRatingReasons].
const shipperRatingLabels = ['Ponctuel', 'Soigneux', 'Aimable', 'Bonne communication'];

/// Nature d'un ajustement, en clair.
String adjustmentLabel(AdjustmentType t) => switch (t) {
      AdjustmentType.overweight => 'Surpoids',
      AdjustmentType.waiting => 'Attente au chargement',
      AdjustmentType.extraPackages => 'Colis en plus',
      _ => 'Frais imprévus',
    };

/// Où en est la décision sur un ajustement.
String adjustmentState(AdjustmentStatus s) => switch (s) {
      AdjustmentStatus.pendingShipper => 'À valider',
      AdjustmentStatus.acceptedByShipper => 'Accepté',
      AdjustmentStatus.pendingArbitration => 'Arbitrage ILT',
      AdjustmentStatus.approvedByAdmin => 'Validé par ILT',
      AdjustmentStatus.rejectedByAdmin => 'Refusé par ILT',
      AdjustmentStatus.withdrawn => 'Retiré',
      AdjustmentStatus.unknown => '',
    };

/// Un paiement à faire : acompte, solde (à distance ou avec le code du transporteur) ou reste dû.
class PayRequest {
  const PayRequest({required this.missionId, required this.purpose, required this.amount, required this.operator, required this.phone, required this.label, this.shortCode, this.qrToken, this.outstanding = false});
  final String missionId;
  final PaymentPurpose purpose;

  /// Montant attendu, affiché (le serveur le recalcule) ; frais de paiement en sus.
  final int amount;

  /// Clé de [mobileMoney] (mtn, moov, celtiis).
  final String operator;

  /// Numéro local à 10 chiffres, à débiter : la demande de paiement arrive sur ce téléphone.
  final String phone;

  /// « Acompte », « Solde », « Montant dû ».
  final String label;
  final String? shortCode;
  final String? qrToken;

  /// Règlement d'un reste dû (course close) : on revient à l'écran du montant dû.
  final bool outstanding;

  /// Même paiement, avec l'opérateur et le numéro choisis dans le formulaire du payeur.
  PayRequest withPayer(String operator, String phone) => PayRequest(
        missionId: missionId,
        purpose: purpose,
        amount: amount,
        operator: operator,
        phone: phone,
        label: label,
        shortCode: shortCode,
        qrToken: qrToken,
        outstanding: outstanding,
      );
}

/// Ce que le serveur dit des courses du chargeur, au-delà de [AppStore.courses].
class ShipperState {
  /// Course complète, par identifiant.
  final details = <String, MissionDto>{};

  /// Dernier statut connu de chaque paiement ouvert, et motif d'un échec.
  final paymentStatus = <String, PaymentStatus>{};
  final paymentFailure = <String, String?>{};

  /// Pagination de la liste des courses.
  int total = 0;
  int page = 0;
  bool hasMore = false;

  /// Reste dû signalé par le serveur (409 OUTSTANDING_BALANCE), en attendant d'être réglé.
  int owedTotal = 0;
  List<OwedMission> owed = const [];

  /// Réclamations, par course.
  final disputes = <String, List<DisputeDto>>{};

  /// Oublie tout (déconnexion).
  void clear() {
    details.clear();
    paymentStatus.clear();
    paymentFailure.clear();
    total = 0;
    page = 0;
    hasMore = false;
    owedTotal = 0;
    owed = const [];
    disputes.clear();
  }
}

/// Paiement à suivre plutôt qu'un échec : `details.paymentId` d'un 409 PAYMENT_IN_PROGRESS (débit
/// en attente sur le téléphone) ou PAYMENT_ALREADY_CONFIRMED (déjà payé). Nul sinon.
String? existingPaymentOf(ApiException e) {
  if (e.status != 409 || (e.code != 'PAYMENT_IN_PROGRESS' && e.code != 'PAYMENT_ALREADY_CONFIRMED')) return null;
  final d = e.details;
  final id = d is Map ? d['paymentId'] : null;
  return id is String && id.isNotEmpty ? id : null;
}

// ───────────── Lecture des courses du serveur ─────────────

String _dayLabel(DateTime d) {
  final now = DateTime.now();
  if (DateUtils.isSameDay(d, now)) return 'aujourd’hui';
  return '${d.day} ${_months[d.month - 1]}';
}

/// Lieu d'une course : la ville se lit à la fin de l'adresse.
Place _missionPlace(MissionPlace p) {
  final details = p.details?.trim() ?? '';
  return Place(p.address, details.isEmpty ? p.address : '$details · ${p.address}', p.location.lat, p.location.lng);
}

String _loadText(MissionGoods g) {
  if (!g.byWeight) return '${formatNumber((g.volumeM3 ?? 0).round())} m³';
  final kg = g.weightKg ?? 0;
  if (kg < 1000) return '$kg kg';
  final t = kg / 1000;
  return '${t == t.roundToDouble() ? t.toStringAsFixed(0) : t.toStringAsFixed(1).replaceAll('.', ',')} t';
}

/// Course complète du serveur → course affichée. [previous] garde la note et la position du camion.
Course courseFromMission(MissionDto m, {Course? previous, List<GoodsCategoryDto> goods = const []}) {
  final code = m.goods.categoryCode ?? goods.where((g) => g.id == m.goods.categoryId).firstOrNull?.code;
  final category = goodsCodes.entries.where((e) => e.value == code).firstOrNull?.key ?? 'Marchandise';
  final a = m.amounts;
  return Course(
    ref: m.reference,
    from: _missionPlace(m.pickup),
    to: _missionPlace(m.dropoff),
    date: _dayLabel(m.scheduledAt ?? m.createdAt),
    price: a.totalAmount - a.adjustmentsAmount,
    vehicle: Vehicle.ofCode(m.vehicleCategory.code) ?? Vehicle.truck,
    cargo: '$category · ${_loadText(m.goods)} · ${m.goods.packagesCount} colis',
    status: m.status.courseStatus,
    adjustment: a.adjustmentsAmount,
    carrier: m.driver?.name ?? '',
    plate: m.vehicle?.plateNumber ?? '',
    recipient: m.recipientName,
    operator: previous?.operator ?? 'mtn',
    code: m.deliveryCode ?? '',
    id: m.id,
    serverStatus: m.status,
    depositAmount: a.depositAmount,
    outstandingAmount: a.outstandingAmount,
    deliveryCode: m.deliveryCode,
    distanceM: m.distanceM,
    balanceAmount: a.balanceAmount,
  )
    ..rating = previous?.rating
    ..truck = previous?.truck
    ..etaAt = previous?.etaAt
    ..etaSeconds = previous?.etaSeconds
    ..remainingM = previous?.remainingM;
}

/// Ligne de la liste du serveur → course affichée. Sans coordonnées : celles du détail s'il est connu.
Course courseFromSummary(MissionSummaryDto s, {Course? previous, MissionDto? detail, List<GoodsCategoryDto> goods = const []}) {
  if (detail != null && detail.status == s.status) return courseFromMission(detail, previous: previous, goods: goods);
  final known = detail == null ? null : courseFromMission(detail, previous: previous, goods: goods);
  return Course(
    ref: s.reference,
    from: known?.from ?? Place(s.pickupAddress, s.pickupAddress, 0, 0),
    to: known?.to ?? Place(s.dropoffAddress, s.dropoffAddress, 0, 0),
    date: _dayLabel(s.scheduledAt ?? s.createdAt),
    price: s.totalAmount - (known?.adjustment ?? 0),
    vehicle: Vehicle.ofCode(s.vehicleCategory.code) ?? Vehicle.truck,
    cargo: known?.cargo ?? '',
    status: s.status.courseStatus,
    adjustment: known?.adjustment ?? 0,
    carrier: known?.carrier ?? '',
    plate: known?.plate ?? '',
    recipient: known?.recipient ?? '',
    operator: previous?.operator ?? 'mtn',
    code: known?.deliveryCode ?? '',
    id: s.id,
    serverStatus: s.status,
    depositAmount: s.depositAmount,
    outstandingAmount: s.outstandingAmount,
    deliveryCode: known?.deliveryCode,
    distanceM: known?.distanceM,
    balanceAmount: known?.balanceAmount,
  )
    ..rating = previous?.rating
    ..truck = previous?.truck
    ..etaAt = previous?.etaAt
    ..etaSeconds = previous?.etaSeconds
    ..remainingM = previous?.remainingM;
}

extension StoreShipper on AppStore {
  Backend get _shipperApi => api!;

  /// Course complète du serveur, si elle est chargée.
  MissionDto? detailOf(Course c) => c.id == null ? null : shipping.details[c.id];

  /// Ajustements que le chargeur doit accepter ou refuser.
  List<AdjustmentDto> pendingAdjustments(Course c) => [...?detailOf(c)?.adjustments.where((a) => a.status == AdjustmentStatus.pendingShipper)];

  /// Courses dont une part du prix reste due (bloque toute nouvelle commande).
  List<Course> get owedCourses => courses.where((c) => c.outstandingAmount > 0).toList();

  /// Nombre total de courses (le serveur pagine).
  int get courseCount => live && shipping.total > courses.length ? shipping.total : courses.length;

  Course? _courseById(String id) => courses.where((c) => c.id == id).firstOrNull;

  void _upsertCourse(Course c) {
    final i = courses.indexWhere((x) => x.id == c.id);
    if (i >= 0) {
      courses[i] = c;
    } else {
      courses.insert(0, c);
    }
  }

  // ───────────── Liste ─────────────

  /// Recharge les données du chargeur (appelé par `refresh`) : les courses en cours, puis la
  /// première page de toutes les courses.
  /// Une erreur du serveur ou du réseau garde la liste connue, sans empêcher la connexion.
  Future<void> _refreshShipper() async {
    if (!live) return;
    final ApiPage<MissionSummaryDto> ongoing, first;
    try {
      ongoing = await _shipperApi.missions(statuses: _ongoingStatuses, perPage: 50);
      first = await _shipperApi.missions();
    } on ApiException {
      return;
    }
    update(() {
      final previous = {for (final c in courses) c.id: c};
      final seen = <String>{};
      final merged = <Course>[];
      for (final s in [...ongoing.items, ...first.items]) {
        if (!seen.add(s.id)) continue;
        merged.add(courseFromSummary(s, previous: previous[s.id], detail: shipping.details[s.id], goods: goodsCategories));
      }
      courses
        ..clear()
        ..addAll(merged);
      shipping
        ..total = first.total
        ..page = 1
        ..hasMore = first.hasMore;
      if (owedCourses.isEmpty) {
        shipping
          ..owed = const []
          ..owedTotal = 0;
      }
    });
  }

  /// Page suivante de la liste des courses.
  Future<void> loadMoreCourses() async {
    if (!live || !shipping.hasMore) return;
    final next = await _shipperApi.missions(page: shipping.page + 1);
    update(() {
      for (final s in next.items) {
        if (_courseById(s.id) == null) courses.add(courseFromSummary(s, detail: shipping.details[s.id], goods: goodsCategories));
      }
      shipping
        ..page = next.page
        ..total = next.total
        ..hasMore = next.hasMore;
    });
  }

  /// Recharge une course complète et la rend. En démonstration : la course en mémoire.
  Future<Course> loadCourse(String ref) async {
    if (!live) return course(ref);
    // Pas course(ref) : elle retombe sur la course en cours quand la référence est inconnue.
    final id = courses.where((c) => c.id == ref || c.ref == ref).firstOrNull?.id ?? ref;
    final m = await _shipperApi.mission(id);
    late Course loaded;
    update(() {
      shipping.details[m.id] = m;
      loaded = courseFromMission(m, previous: _courseById(m.id), goods: goodsCategories);
      _upsertCourse(loaded);
    });
    return loaded;
  }

  /// Recharge une course sans gêner l'écran si le réseau manque.
  void _reloadQuietly(String id) {
    loadCourse(id).then((_) {}, onError: (Object _) {});
  }

  // ───────────── Commande ─────────────

  /// Commande la demande chiffrée : envoie les photos, crée la course (PENDING_DEPOSIT, ou SEARCHING
  /// sans acompte). Devis expiré : la demande est rechiffrée et l'erreur remonte pour prévenir.
  /// Reste dû : [ShipperState.owed] est rempli et l'erreur OUTSTANDING_BALANCE remonte.
  ///
  /// La course créée est gardée dans le brouillon ([Draft.missionId]) : tant qu'elle attend son
  /// acompte, un nouvel essai de paiement la reprend au lieu d'en créer une seconde (un devis
  /// expiré entre-temps donnerait un nouveau devis, donc une nouvelle course).
  Future<Course> orderDraft() async {
    final d = draft;
    final ordered = d.missionId;
    if (ordered != null) {
      try {
        final c = await loadCourse(ordered);
        if (c.serverStatus == MissionStatus.pendingDeposit) return c;
        // Annulée ou expirée sans acompte : on recommande.
        if (c.serverStatus?.isFinal ?? false) {
          d.missionId = null;
        } else {
          return c;
        }
      } on ApiException catch (e) {
        if (e.status != 404) rethrow;
        d.missionId = null;
      }
    }
    if (d.quote == null || d.quote!.expiresAt.isBefore(DateTime.now())) {
      await _priceDraft();
      if (d.quote != null) throw const ApiException(422, 'QUOTE_EXPIRED', 'Quote refreshed before ordering.');
    }
    final keys = <String>[];
    for (final path in d.photos.where((p) => p != 'demo').take(4)) {
      final bytes = await XFile(path).readAsBytes();
      keys.add(await _shipperApi.uploadFile(FilePurpose.missionPhoto, bytes, path.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg'));
    }
    String text(Place p) => p.detail.isEmpty || p.detail == p.name ? p.name : '${p.name}, ${p.detail}';
    final MissionDto m;
    try {
      m = await _shipperApi.createMission(
        quoteId: d.quote!.id,
        pickupAddress: text(d.pickup),
        dropoffAddress: text(d.to),
        recipientName: d.recipientName.trim(),
        recipientPhone: intlPhone(d.recipientPhone),
        goodsPhotoKeys: keys,
        scheduledAt: d.scheduled,
      );
    } on ApiException catch (e) {
      if (e.code == 'QUOTE_EXPIRED') await _priceDraft();
      if (e.code == 'OUTSTANDING_BALANCE') {
        final (total, missions) = OwedMission.fromDetails(e.details);
        update(() {
          shipping
            ..owedTotal = total
            ..owed = missions;
        });
      }
      rethrow;
    }
    late Course created;
    update(() {
      d.missionId = m.id;
      shipping.details[m.id] = m;
      created = courseFromMission(m, goods: goodsCategories);
      _upsertCourse(created);
      shipping.total++;
    });
    return created;
  }

  /// Demande payée : on repart d'un brouillon vide.
  void resetDraft() => update(() => draft = Draft(dropoff: live ? null : Mock.arzeke));

  // ───────────── Paiements ─────────────

  /// Ouvre le paiement chez le serveur. Rejouer la même [idempotencyKey] rend le même paiement.
  /// Un paiement déjà en cours sur le téléphone (409 PAYMENT_IN_PROGRESS) ou déjà confirmé
  /// (409 PAYMENT_ALREADY_CONFIRMED) est relu et rendu : c'est lui qu'on suit.
  Future<PaymentDto> startPayment(PayRequest r, String idempotencyKey) async {
    final PaymentDto p;
    try {
      p = await _shipperApi.createPayment(
        r.missionId,
        purpose: r.purpose,
        operator: r.operator.toUpperCase(),
        phone: intlPhone(r.phone),
        shortCode: r.shortCode,
        qrToken: r.qrToken,
        idempotencyKey: idempotencyKey,
      );
    } on ApiException catch (e) {
      final existing = existingPaymentOf(e);
      if (existing == null) rethrow;
      return refreshPayment(existing);
    }
    _applyPayment(p);
    final c = _courseById(r.missionId);
    if (c != null) update(() => c.operator = r.operator);
    return p;
  }

  /// À la fermeture du widget : le serveur relit le statut chez KKiaPay.
  Future<PaymentDto> checkPayment(String paymentId, {String? transactionId}) async {
    final p = await _shipperApi.checkPayment(paymentId, transactionId: transactionId);
    _applyPayment(p);
    return p;
  }

  /// Secours du temps réel : relit le paiement.
  Future<PaymentDto> refreshPayment(String paymentId) async {
    final p = await _shipperApi.payment(paymentId);
    _applyPayment(p);
    return p;
  }

  void _applyPayment(PaymentDto p) => _paymentChanged(p.id, p.missionId, p.status, p.failureReason);

  void _paymentChanged(String paymentId, String missionId, PaymentStatus status, String? failure) {
    final before = shipping.paymentStatus[paymentId];
    if (before == status) return;
    // Un résultat final ne revient pas en arrière (événement en retard).
    if (before != null && before.isFinal) return;
    update(() {
      shipping.paymentStatus[paymentId] = status;
      shipping.paymentFailure[paymentId] = failure;
    });
    if (status == PaymentStatus.succeeded && missionId.isNotEmpty) {
      _reloadQuietly(missionId);
      if (shipping.owed.any((o) => o.id == missionId)) {
        update(() {
          shipping
            ..owed = shipping.owed.where((o) => o.id != missionId).toList()
            ..owedTotal = shipping.owed.fold(0, (sum, o) => sum + o.outstandingAmount);
        });
      }
    }
  }

  // ───────────── Ajustements ─────────────

  Future<void> acceptAdjustment(Course c, AdjustmentDto a) async {
    await _shipperApi.acceptAdjustment(c.id!, a.id);
    await loadCourse(c.id!);
  }

  Future<void> refuseAdjustment(Course c, AdjustmentDto a, String note) async {
    await _shipperApi.refuseAdjustment(c.id!, a.id, note);
    await loadCourse(c.id!);
  }

  // ───────────── Annulation, reçus, notation, réclamation ─────────────

  /// Ce que coûterait l'annulation maintenant. En démonstration : le barème de la maquette.
  Future<CancellationPreviewDto> cancellationPreview(Course c) async {
    if (!live || c.id == null) {
      final rate = switch (c.status) { CourseStatus.enRoute => 10, CourseStatus.arrived => 30, _ => 0 };
      final fee = c.deposit * rate ~/ 100;
      return CancellationPreviewDto(status: MissionStatus.unknown, cancellable: c.status.active, free: fee == 0, depositPaid: c.deposit, retainedAmount: fee, refundAmount: c.deposit - fee);
    }
    return _shipperApi.cancellationPreview(c.id!);
  }

  /// Annule la course. [reason] : un des [shipperCancelReasons].
  Future<void> cancelCourse(Course c, String reason, {String? note}) async {
    if (!live || c.id == null) return cancel(c);
    final m = await _shipperApi.cancelMission(c.id!, reason, note: note);
    update(() {
      shipping.details[m.id] = m;
      _upsertCourse(courseFromMission(m, previous: c, goods: goodsCategories));
    });
  }

  /// Lien du reçu PDF du serveur. Pendant sa préparation (409 RESOURCE_BUSY), on réessaie.
  Future<String> receiptUrl(Course c, String kind, {Duration pause = const Duration(seconds: 2), int attempts = 4}) async {
    for (var i = 1;; i++) {
      try {
        return (await _shipperApi.receipt(c.id!, kind)).url;
      } on ApiException catch (e) {
        if (e.code != 'RESOURCE_BUSY' || i >= attempts) rethrow;
        await Future<void>.delayed(pause);
      }
    }
  }

  /// Note le transporteur. [reasons] : codes de [shipperRatingReasons].
  Future<void> rateCourse(Course c, int score, {List<String> reasons = const [], String? comment}) async {
    if (live && c.id != null) await _shipperApi.rateMission(c.id!, RatingRequest(score, reasons: reasons, comment: comment));
    update(() => c.rating = score);
  }

  Future<List<DisputeDto>> loadDisputes(Course c) async {
    if (!live || c.id == null) return const [];
    final list = await _shipperApi.disputes(c.id!);
    update(() => shipping.disputes[c.id!] = list);
    return list;
  }

  Future<DisputeDto?> openDispute(Course c, String description) async {
    if (!live || c.id == null) return null;
    final d = await _shipperApi.openDispute(c.id!, description);
    update(() => shipping.disputes[c.id!] = [d, ...?shipping.disputes[c.id!]]);
    _reloadQuietly(c.id!);
    return d;
  }

  // ───────────── Temps réel ─────────────

  /// Abonnements au temps réel du chargeur (`mission:status`, `mission:location`,
  /// `mission:adjustment`, `payment:status`), ouverts à la connexion.
  List<StreamSubscription<Object?>> _shipperListeners(Realtime rt) => [
        rt.missionStatus.listen((e) {
          final c = _courseById(e.missionId);
          if (c != null) {
            update(() {
              c
                ..serverStatus = e.to
                ..status = e.to.courseStatus;
            });
          }
          _reloadQuietly(e.missionId);
        }),
        rt.missionLocation.listen((e) {
          final c = _courseById(e.missionId);
          if (c == null) return;
          update(() {
            c
              ..truck = Place(c.carrier.isEmpty ? 'Transporteur' : c.carrier, '', e.lat, e.lng)
              ..etaAt = e.etaAt ?? (e.etaSeconds == null ? c.etaAt : DateTime.now().add(Duration(seconds: e.etaSeconds!)))
              ..etaSeconds = e.etaSeconds ?? c.etaSeconds
              ..remainingM = e.distanceM ?? c.remainingM;
          });
        }),
        rt.missionAdjustment.listen((e) => _reloadQuietly(e.missionId)),
        rt.paymentStatus.listen((e) => _paymentChanged(e.paymentId, e.missionId, e.status, e.failureReason)),
      ];
}
