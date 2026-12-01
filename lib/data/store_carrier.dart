part of 'store.dart';

// Transporteur, mode serveur (lots 5, 6, 8 et 9) : disponibilité, envoi des positions, offres,
// étapes de mission (photos, ajustements, QR du solde, code de livraison), annulation, notation
// du chargeur, gains, relevé et retraits.

/// Position actuelle de l'appareil, fournie par l'écran (GPS) ; nulle si inconnue.
typedef PositionSource = Future<LocationPoint?> Function();

/// Intervalle d'envoi des positions. Le serveur en accepte une toutes les 3 s au plus
/// (`SET … PX 3000 NX`) : 4 s laissent une marge à la gigue du minuteur et du réseau.
const kLocationInterval = Duration(seconds: 4);

/// Points gardés pour l'envoi HTTP quand le temps réel est coupé : envoyés par lots de 5 à 20.
const _batchMin = 5, _batchMax = 20, _pendingMax = 200;

/// Ce que le serveur dit de l'activité du transporteur.
class CarrierState {
  Availability availability = Availability.offline;

  /// Faux quand le serveur refuse le passage en ligne ; [reasons] dit pourquoi.
  bool eligible = true;
  List<String> reasons = const [];

  /// Offres reçues, pas encore acceptées ni refusées.
  final offers = <Mission>[];

  /// Offres retirées pendant la session : dispatchId → raison (TAKEN, CANCELLED, EXPIRED, RELEASED).
  final withdrawn = <String, String>{};

  /// Mission en cours (ou la dernière terminée, le temps de la noter), avec son détail.
  Mission? current;

  final upcoming = <Mission>[];
  final done = <Mission>[];
  int doneTotal = 0;

  /// Solde, retraits en cours et gains de la période choisie.
  CarrierBalanceDto? balance;
  final ledger = <LedgerEntryDto>[];
  final payouts = <PayoutDto>[];

  /// La mission en cours a été rouverte une fois au lancement.
  bool resumed = false;

  /// Dernier refus d'une position par le serveur (OUT_OF_SERVICE_AREA…), pour information.
  String? locationIssue;

  Timer? _ticker;
  PositionSource? _position;

  /// Écrans qui demandent le suivi (coques du transporteur) : une coque qui en remplace une
  /// autre ne doit pas l'arrêter. Le suivi tourne tant qu'il y en a une et que l'app est visible.
  int _trackers = 0;
  bool _paused = false;
  bool _ticking = false;
  bool _flushing = false;
  final _pending = <LocationPoint>[];

  bool get online => availability == Availability.online || availability == Availability.onMission;

  /// Une mission est engagée et pas encore livrée.
  bool get inProgress => current != null && current!.status.hasDriver;

  bool get tracking => _ticker != null;

  /// Positions en attente d'envoi HTTP (tests).
  List<LocationPoint> get pendingPoints => List.unmodifiable(_pending);

  /// Oublie tout (déconnexion).
  void clear() {
    _ticker?.cancel();
    _ticker = null;
    _position = null;
    _trackers = 0;
    _paused = false;
    _pending.clear();
    availability = Availability.offline;
    eligible = true;
    reasons = const [];
    offers.clear();
    withdrawn.clear();
    current = null;
    upcoming.clear();
    done.clear();
    doneTotal = 0;
    balance = null;
    ledger.clear();
    payouts.clear();
    resumed = false;
    locationIssue = null;
  }
}

/// Lit `details.attemptsLeft` d'une erreur INVALID_DELIVERY_CODE.
int? attemptsLeftOf(ApiException e) {
  final d = e.details;
  return d is Map && d['attemptsLeft'] is num ? (d['attemptsLeft'] as num).toInt() : null;
}

/// Lit `details.distanceM` d'une erreur NOT_AT_LOCATION.
int? distanceOf(ApiException e) {
  final d = e.details;
  return d is Map && d['distanceM'] is num ? (d['distanceM'] as num).toInt() : null;
}

extension StoreCarrier on AppStore {
  CarrierState get _d => driving;

  /// Recharge les données du transporteur (appelé par `refresh`, une fois le dossier actif).
  /// Une partie en échec n'empêche pas les autres, ni la connexion.
  Future<void> _refreshCarrier() async {
    Future<void> soft(Future<void> f) => f.catchError((Object e) {
          if (e is! ApiException) throw e;
        });
    await Future.wait([soft(loadAvailability()), soft(loadOffers()), soft(loadMissions()), soft(loadEarnings()), soft(loadPayouts())]);
  }

  /// Abonnements au temps réel du transporteur.
  List<StreamSubscription<Object?>> _carrierListeners(Realtime rt) => [
        rt.dispatchRequest.listen((o) => update(() {
              _d.offers
                ..removeWhere((m) => m.dispatchId == o.dispatchId || m.id == o.missionId)
                ..insert(0, Mission.fromOffer(o));
              _d.withdrawn.remove(o.dispatchId);
            })),
        rt.dispatchWithdrawn.listen((e) => update(() {
              for (final m in _d.offers.where((m) => m.id == e.missionId || m.dispatchId == e.dispatchId)) {
                _d.withdrawn[m.dispatchId!] = e.reason;
              }
              _d.offers.removeWhere((m) => m.id == e.missionId || m.dispatchId == e.dispatchId);
            })),
        rt.missionStatus.listen((e) {
          final current = _d.current;
          if (current != null && current.id == e.missionId) {
            update(() => current.status = e.to);
            _ignore(openMission(e.missionId));
          } else if (e.to.hasDriver && e.to != MissionStatus.accepted && !_d.inProgress) {
            // Mission confiée par l'équipe ILT (réattribution) : elle devient la mission en cours.
            // Programmée (ACCEPTED), elle rejoint les missions à venir (rechargées plus bas).
            _ignore(openMission(e.missionId));
          }
          if (e.to.isFinal || e.to == MissionStatus.delivered || e.to == MissionStatus.searching || e.to == MissionStatus.accepted) {
            _ignore(loadMissions());
            _ignore(loadAvailability());
          }
        }),
        rt.missionAdjustment.listen((e) {
          if (_d.current?.id == e.missionId) _ignore(openMission(e.missionId));
        }),
        rt.carrierBalance.listen((e) {
          final b = _d.balance;
          if (b != null) update(() => _d.balance = CarrierBalanceDto(e.balance, b.pendingPayoutsAmount, b.minPayoutAmount, b.earnings));
          _ignore(loadEarnings());
          if (e.payoutId != null) _ignore(loadPayouts());
          if (e.entryType != null) _ignore(loadLedger());
        }),
      ];

  void _ignore(Future<void> f) => f.catchError((Object _) {});

  // ───────────── Disponibilité ─────────────

  void _applyAvailability(AvailabilityDto a) {
    _d
      ..availability = a.availability
      ..eligible = a.eligible
      ..reasons = a.reasons;
    online = _d.online;
  }

  /// Motif NO_VEHICLE (dossier tout juste approuvé) : le transporteur prend son véhicule validé.
  Future<void> loadAvailability() async {
    if (!live) return;
    var a = await _api.availability();
    if (a.reasons.contains('NO_VEHICLE')) {
      try {
        if (await _api.driveOwnVehicle()) a = await _api.availability();
      } on ApiException {
        // Les motifs du serveur restent affichés.
      }
    }
    update(() => _applyAvailability(a));
  }

  /// Passe en ligne ou hors ligne. Refus DRIVER_NOT_ELIGIBLE : les motifs vont dans `driving.reasons`
  /// et l'erreur remonte à l'écran.
  ///
  /// Motif NO_VEHICLE seul : le transporteur prend d'abord son véhicule validé, puis réessaie.
  Future<void> setOnline(bool on) async {
    if (!live) return update(() => online = on);
    try {
      AvailabilityDto a;
      try {
        a = await _api.setAvailability(on);
      } on ApiException catch (e) {
        final d = e.details;
        final noVehicle = e.code == 'DRIVER_NOT_ELIGIBLE' && d is Map && asStrings(d['reasons']).contains('NO_VEHICLE');
        if (!on || !noVehicle || !await _api.driveOwnVehicle()) rethrow;
        a = await _api.setAvailability(on);
      }
      update(() => _applyAvailability(a));
      if (on) await loadOffers();
    } on ApiException catch (e) {
      if (e.code == 'DRIVER_NOT_ELIGIBLE') {
        final d = e.details;
        update(() {
          _d
            ..eligible = false
            ..reasons = d is Map ? asStrings(d['reasons']) : const [];
        });
      }
      rethrow;
    }
    if (!_d.online) update(_d.offers.clear);
  }

  // ───────────── Positions ─────────────

  /// Envoie la position toutes les [kLocationInterval] tant que l'app est au premier plan
  /// et que le transporteur est en ligne ou en mission. Sans effet en démonstration.
  ///
  /// Chaque appel doit être suivi d'un [stopTracking] : le suivi ne s'arrête qu'au dernier, si bien
  /// qu'une coque qui remplace l'autre (retour à l'accueil) ne le coupe pas.
  void startTracking(PositionSource source) {
    if (!live) return;
    _d._position = source;
    _d._trackers++;
    _syncTracking();
  }

  /// Rend la demande faite par [startTracking]. Les points en attente partent plus tard.
  void stopTracking() {
    if (_d._trackers > 0) _d._trackers--;
    _syncTracking();
  }

  /// App en arrière-plan ([paused] vrai) ou revenue au premier plan : le suivi s'arrête ou reprend,
  /// sans toucher aux demandes des écrans.
  void pauseTracking(bool paused) {
    _d._paused = paused;
    _syncTracking();
  }

  void _syncTracking() {
    final run = live && _d._trackers > 0 && !_d._paused;
    if (run) {
      _d._ticker ??= Timer.periodic(kLocationInterval, (_) => reportPosition());
    } else {
      _d._ticker?.cancel();
      _d._ticker = null;
    }
  }

  /// Un envoi : par le temps réel, ou mis de côté pour `POST /driver/locations` s'il est coupé.
  Future<void> reportPosition() async {
    final source = _d._position;
    if (!live || source == null || !_d.online || _d._ticking) return;
    _d._ticking = true;
    try {
      final point = await source();
      if (point == null) return;
      final rt = realtime;
      final ack = rt == null ? const LocationAck(false, 'DISCONNECTED') : await rt.emitLocation(point);
      if (ack.accepted) {
        _d.locationIssue = null;
        if (_d._pending.isNotEmpty) await _flushPositions();
        return;
      }
      switch (ack.reason) {
        case 'DISCONNECTED' || 'ERROR':
          _d._pending.add(point);
          if (_d._pending.length > _pendingMax) _d._pending.removeAt(0);
          if (_d._pending.length >= _batchMin) await _flushPositions();
        case 'OFFLINE':
          await loadAvailability();
        default:
          _d.locationIssue = ack.reason;
      }
    } catch (_) {
      // Réseau ou GPS indisponible : on réessaie au prochain tour.
    } finally {
      _d._ticking = false;
    }
  }

  Future<void> _flushPositions() async {
    if (_d._flushing) return;
    _d._flushing = true;
    try {
      while (_d._pending.isNotEmpty) {
        final batch = _d._pending.take(_batchMax).toList();
        try {
          await _api.sendLocations(batch);
        } on ApiException catch (e) {
          if (e.isNetwork) return;
          if (e.status == 409) await loadAvailability();
          // Refus définitif (hors zone, hors ligne) : ces points ne seront jamais acceptés.
        }
        _d._pending.removeRange(0, batch.length);
      }
    } finally {
      _d._flushing = false;
    }
  }

  // ───────────── Offres ─────────────

  Future<void> loadOffers() async {
    if (!live) return;
    final list = await _api.dispatches();
    update(() => _d.offers
      ..clear()
      ..addAll(list.map(Mission.fromOffer)));
  }

  Mission? offer(String? dispatchId) => _d.offers.where((m) => m.dispatchId == dispatchId).firstOrNull;

  /// Accepte l'offre. Mission immédiate : elle devient la mission en cours. Mission programmée
  /// (ACCEPTED) : elle rejoint les missions à venir et le transporteur reste en ligne, comme le
  /// serveur le dit. 409 MISSION_ALREADY_TAKEN : l'offre disparaît.
  Future<Mission> acceptOffer(Mission offer) async {
    try {
      final accepted = await _api.acceptDispatch(offer.dispatchId!);
      if (accepted.status == MissionStatus.accepted) {
        update(() {
          _d.offers.removeWhere((m) => m.id == offer.id);
          offer.status = accepted.status;
          _d.upcoming
            ..removeWhere((m) => m.id == offer.id)
            ..add(offer);
        });
        try {
          final mission = Mission.fromDetail(await _api.driverMission(accepted.missionId));
          update(() {
            final i = _d.upcoming.indexWhere((m) => m.id == mission.id);
            if (i >= 0) _d.upcoming[i] = mission;
          });
          return mission;
        } on ApiException {
          return offer;
        }
      }
      update(() {
        _d.offers.removeWhere((m) => m.id == offer.id);
        offer.status = accepted.status;
        _d.current = offer;
        _d.availability = Availability.onMission;
        online = true;
      });
      return await openMission(accepted.missionId);
    } on ApiException catch (e) {
      if (e.status == 409 || e.status == 404) {
        update(() {
          _d.offers.removeWhere((m) => m.id == offer.id);
          _d.withdrawn[offer.dispatchId!] = e.code == 'MISSION_ALREADY_TAKEN' ? 'TAKEN' : 'EXPIRED';
        });
      }
      rethrow;
    }
  }

  /// Fin du compte à rebours : l'offre disparaît sans attendre le serveur.
  void expireOffer(Mission offer) => update(() {
        if (_d.offers.remove(offer)) _d.withdrawn[offer.dispatchId!] = 'EXPIRED';
      });

  Future<void> declineOffer(Mission offer) async {
    update(() => _d.offers.removeWhere((m) => m.id == offer.id));
    try {
      await _api.declineDispatch(offer.dispatchId!);
    } on ApiException catch (e) {
      // Déjà retirée côté serveur : rien à faire.
      if (e.status != 409 && e.status != 404) rethrow;
    }
  }

  // ───────────── Missions ─────────────

  /// Listes à venir, en cours et terminées ; la mission en cours est rechargée en détail.
  Future<void> loadMissions() async {
    if (!live) return;
    final current = await _api.driverMissions(DriverMissionScope.current);
    final upcoming = await _api.driverMissions(DriverMissionScope.upcoming);
    final done = await _api.driverMissions(DriverMissionScope.done);
    final ongoing = current.items.firstOrNull;
    update(() {
      _d.upcoming
        ..clear()
        ..addAll(upcoming.items.map(Mission.fromSummary));
      _d.done
        ..clear()
        ..addAll(done.items.map(Mission.fromSummary));
      _d.doneTotal = done.total;
      if (ongoing == null && (_d.current?.status.hasDriver ?? false)) _d.current = null;
    });
    if (ongoing != null) await openMission(ongoing.id);
  }

  /// Charge le détail d'une mission ; celle en cours (ou celle qu'on vient de livrer) devient [CarrierState.current].
  Future<Mission> openMission(String id) async {
    final mission = Mission.fromDetail(await _api.driverMission(id));
    final c = _d.current;
    if (c == null || c.id == id || mission.status.hasDriver) update(() => _d.current = mission);
    return mission;
  }

  Mission get _current {
    final c = _d.current;
    if (c == null) throw StateError('Aucune mission en cours');
    return c;
  }

  Future<Mission> _apply(Future<DriverMissionDto> step) async {
    final mission = Mission.fromDetail(await step);
    update(() => _d.current = mission);
    return mission;
  }

  Future<Mission> startMission() => _apply(_api.startMission(_current.id));

  /// 422 NOT_AT_LOCATION si la position est trop loin du chargement.
  Future<Mission> arrivePickup(LatLng at) => _apply(_api.arrivePickup(_current.id, at));

  Future<Mission> departMission() => _apply(_api.depart(_current.id));

  Future<Mission> arriveDestination(LatLng at) => _apply(_api.arriveDestination(_current.id, at));

  /// Dépose les photos ([paths] locaux) puis les rattache à la mission.
  Future<void> addMissionPhotos(PhotoKind kind, List<String> paths, {LatLng? at}) async {
    if (paths.isEmpty) return;
    final id = _current.id;
    final keys = [for (final p in paths) await _uploadMissionPhoto(p)];
    await _api.addMissionPhotos(id, kind, keys, at: at);
    await openMission(id);
  }

  Future<String> _uploadMissionPhoto(String path) async {
    // `demo` : photo d'exemple sans fichier (tests automatiques, qui n'ont pas d'appareil photo).
    final bytes = path == 'demo' ? const [0xFF, 0xD8, 0xFF, 0xD9] : await XFile(path).readAsBytes();
    return _api.uploadFile(FilePurpose.missionPhoto, bytes, path.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg');
  }

  /// Déclare un ajustement avec ses preuves (1 à 4 photos). 422 ADJUSTMENT_TOO_HIGH au-delà du plafond.
  Future<void> declareAdjustment(AdjustmentType type, int amount, String note, List<String> photos) async {
    final id = _current.id;
    final keys = [for (final p in photos) await _uploadMissionPhoto(p)];
    await _api.declareAdjustment(id, type, amount, note.trim(), keys);
    await openMission(id);
  }

  Future<void> withdrawAdjustment(AdjustmentDto adjustment) async {
    final id = _current.id;
    await _api.withdrawAdjustment(id, adjustment.id);
    await openMission(id);
  }

  Future<PaymentQrDto> paymentQr() => _api.paymentQr(_current.id);

  /// Livraison par le code du destinataire. 422 INVALID_DELIVERY_CODE ([attemptsLeftOf]), 423 DELIVERY_CODE_LOCKED.
  Future<Mission> deliverWithCode(String code, {LatLng? at}) async {
    try {
      final mission = await _apply(_api.deliver(_current.id, code, at: at));
      _ignore(loadAvailability());
      _ignore(loadMissions());
      _ignore(loadEarnings());
      return mission;
    } on ApiException catch (e) {
      final left = attemptsLeftOf(e) ?? (e.code == 'DELIVERY_CODE_LOCKED' ? 0 : null);
      final detail = _d.current?.detail;
      if (left != null && detail != null) _ignore(openMission(detail.id));
      rethrow;
    }
  }

  /// Annule la mission en cours. Avant le chargement elle repart en recherche ; au chargement, [note] est exigée.
  Future<void> cancelDriverMission(String reason, {String? note}) async {
    await _api.cancelDriverMission(_current.id, reason, note: note);
    update(() => _d.current = null);
    await Future.wait([loadAvailability(), loadMissions()]);
  }

  /// Note du chargeur après la livraison.
  Future<void> rateShipper(String missionId, int score, {List<String> reasons = const [], String? comment}) async {
    if (!live) return update(() => shipperRating = score);
    await _api.rateShipper(missionId, RatingRequest(score, reasons: reasons, comment: comment));
    update(() {
      shipperRating = score;
      if (_d.current?.id == missionId && !(_d.current!.status.hasDriver)) _d.current = null;
    });
  }

  /// Mission livrée et notée (ou notation passée) : elle quitte l'accueil.
  void dismissMission() => update(() {
        if (!(_d.current?.status.hasDriver ?? true)) _d.current = null;
      });

  // ───────────── Gains et retraits ─────────────

  /// Gains de la période (par défaut : les 7 derniers jours, par jour) et solde retirable.
  Future<void> loadEarnings({DateTime? from, DateTime? to, String groupBy = 'day'}) async {
    if (!live) return;
    final now = DateTime.now();
    final start = from ?? DateTime(now.year, now.month, now.day).subtract(const Duration(days: 6));
    final balance = await _api.carrierBalance(from: start, to: to, groupBy: groupBy);
    update(() => _d.balance = balance);
  }

  Future<void> loadLedger() async {
    if (!live) return;
    final page = await _api.ledger(perPage: 50);
    update(() => _d.ledger
      ..clear()
      ..addAll(page.items));
  }

  Future<void> loadPayouts() async {
    if (!live) return;
    final page = await _api.payouts();
    update(() => _d.payouts
      ..clear()
      ..addAll(page.items));
  }

  /// Demande un retrait. [key] : la même clé pour un nouvel essai de la même demande.
  Future<PayoutDto> requestPayout(int amount, String key) async {
    final payout = await _api.requestPayout(amount, key);
    update(() => _d.payouts.insert(0, payout));
    await Future.wait([loadEarnings(), loadLedger()].map((f) => f.catchError((Object _) {})));
    return payout;
  }

  Future<void> cancelPayout(PayoutDto payout) async {
    final cancelled = await _api.cancelPayout(payout.id);
    update(() {
      final i = _d.payouts.indexWhere((p) => p.id == payout.id);
      if (i >= 0) _d.payouts[i] = cancelled;
    });
    await Future.wait([loadEarnings(), loadLedger()].map((f) => f.catchError((Object _) {})));
  }
}
