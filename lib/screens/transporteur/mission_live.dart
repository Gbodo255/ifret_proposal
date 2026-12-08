import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../api/backend.dart';
import '../../data/store.dart';
import '../../routes.dart';
import '../../services/device.dart';
import '../../services/position.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand.dart';
import '../../widgets/extras.dart';
import '../../widgets/forms.dart';
import '../../widgets/layout.dart';
import '../../widgets/ui.dart';
import '../chat_entry.dart';
import 'labels.dart';

// Vie d'une mission côté transporteur : offre, départ, chargement, ajustements,
// arrivée, QR du solde, livraison par code, annulation et notation du chargeur.

/// Passe à l'écran de l'étape où en est la mission.
void _next(BuildContext context, Mission m) {
  final route = liveMissionRoute(m.status);
  if (route == R.t) return context.home(Role.transporteur);
  Navigator.pushReplacementNamed(context, route, arguments: route == R.tNotation ? m.id : null);
}

/// Aucune mission en cours (lien direct, mission annulée entre-temps).
class _NoMission extends StatelessWidget {
  const _NoMission();

  @override
  Widget build(BuildContext context) => Screen(
        top: const TopBar('Mission'),
        foot: [Cta('Retour à l’accueil', onTap: () => context.home(Role.transporteur))],
        children: const [EmptyCard(LucideIcons.truck, 'Aucune mission en cours', 'Les missions acceptées apparaissent ici.')],
      );
}

/// La mission a avancé (temps réel, reprise) : un bouton mène à la bonne étape.
class _Moved extends StatelessWidget {
  const _Moved(this.mission);
  final Mission mission;

  @override
  Widget build(BuildContext context) => Screen(
        top: TopBar(missionStage(mission.status)),
        foot: [Cta('Continuer', onTap: () => _next(context, mission))],
        children: [
          EmptyCard(LucideIcons.route, 'La mission a avancé', '${mission.reference} · ${missionStage(mission.status)}.'),
        ],
      );
}

/// Chargeur ou destinataire, avec appel et message.
class _Contact extends StatelessWidget {
  const _Contact(this.name, this.role, this.phone, {this.missionId});
  final String name;
  final String role;
  final String? phone;
  final String? missionId;

  @override
  Widget build(BuildContext context) {
    final first = name.split(' ').first;
    return Row(
      spacing: 12,
      children: [
        Avatar(name.isEmpty ? '?' : name, size: 32),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(name, style: Ts.b), Lab(role)])),
        if (phone != null && phone!.isNotEmpty) IconBtn(LucideIcons.phone, label: 'Appeler $first', tone: IbTone.outline, onTap: () => callNumber(context, localPhone(phone!))),
        if (missionId != null) IconBtn(LucideIcons.messageCircle, label: 'Écrire à $first', tone: IbTone.primary, onTap: () => openMissionChat(context, missionId!)),
      ],
    );
  }
}

Widget _fact(String label, String value) => Expanded(
      child: AppCard(
        tone: CardTone.soft,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Lab(label, maxLines: 1), Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: Ts.b)],
        ),
      ),
    );

Widget _error(BuildContext context, String text) => Semantics(
      liveRegion: true,
      child: Text(text, style: Ts.small.copyWith(fontWeight: FontWeight.w600, color: context.c.danger)),
    );

// ───────────── Offre et mission programmée ─────────────

/// Offre reçue ([dispatchId]) ou mission programmée acceptée (`R.tMission`).
class LiveMissionScreen extends StatefulWidget {
  const LiveMissionScreen({super.key, this.dispatchId});
  final String? dispatchId;

  @override
  State<LiveMissionScreen> createState() => _LiveMissionScreenState();
}

class _LiveMissionScreenState extends State<LiveMissionScreen> {
  Mission? _offer;
  bool _accepting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _offer ??= context.store.offer(widget.dispatchId);
  }

  Future<void> _accept(Mission offer) async {
    final store = context.store;
    setState(() => _accepting = true);
    try {
      final mission = await store.acceptOffer(offer);
      if (!mounted) return;
      if (mission.status == MissionStatus.accepted) {
        // Mission programmée : elle attend dans « À venir », le transporteur reste disponible.
        toast(context, 'Mission acceptée pour ${whenLabel(mission.scheduledAt)}. Elle est dans tes missions à venir.');
        return context.home(Role.transporteur, tab: 1);
      }
      _next(context, mission);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.userMessage);
    } finally {
      if (mounted) setState(() => _accepting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final offer = _offer;
    if (offer != null) {
      final gone = store.driving.withdrawn[offer.dispatchId];
      if (gone != null && !_accepting) {
        return Screen(
          top: const TopBar('Offre'),
          foot: [Cta('Retour à l’accueil', onTap: () => context.home(Role.transporteur))],
          children: [EmptyCard(LucideIcons.circleSlash, 'Offre retirée', withdrawnLabel(gone))],
        );
      }
      return _offerView(context, offer);
    }
    if (widget.dispatchId != null) {
      return Screen(
        top: const TopBar('Offre'),
        foot: [Cta('Retour à l’accueil', onTap: () => context.home(Role.transporteur))],
        children: [EmptyCard(LucideIcons.circleSlash, 'Offre retirée', withdrawnLabel(store.driving.withdrawn[widget.dispatchId] ?? ''))],
      );
    }
    final m = store.driving.current;
    if (m == null || m.detail == null) return const _NoMission();
    if (m.status != MissionStatus.accepted) return _Moved(m);
    final d = m.detail!;
    return MapSheetScreen(
      mapFraction: .34,
      pickup: m.from,
      dropoff: m.to,
      gap: 12,
      overlay: [
        IconBtn(LucideIcons.arrowLeft, label: 'Retour', tone: IbTone.floating, onTap: () => Navigator.maybePop(context)),
        Tag('Programmée · ${whenLabel(m.scheduledAt)}', tone: Tone.floating),
      ],
      foot: [
        AsyncCta('Je pars vers le chargement', action: () async {
          final next = await store.startMission();
          if (context.mounted) _next(context, next);
        }),
        LinkBtn('Annuler la mission', onTap: () => context.go(R.tAnnulation)),
      ],
      children: [
        _payoutCard(m.earnings),
        AppCard(child: RoutePoints(fromLabel: 'Chargement · ${whenLabel(m.scheduledAt)}', from: d.pickup.address, toLabel: 'Livraison · ${distanceLabel(d.distanceM)} · ${durationLabel(d.durationS)}', to: d.dropoff.address)),
        Row(spacing: 8, children: [_fact('Marchandise', goodsCategory(d.goods)), _fact('Charge', goodsLoad(d.goods))]),
        _Contact(d.shipperName, 'Chargeur', d.shipperPhone, missionId: m.id),
      ],
    );
  }

  Widget _payoutCard(int amount) => AppCard(
        tone: CardTone.yellow,
        child: Row(
          spacing: 12,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [const Text('Ta rémunération', style: Ts.small), Amount(formatNumber(amount), size: 30)],
              ),
            ),
            const Text('Créditée après\nla livraison', textAlign: TextAlign.right, style: Ts.lab),
          ],
        ),
      );

  Widget _offerView(BuildContext context, Mission offer) {
    final store = context.store;
    final o = offer.offer;
    final near = o?.driverDistanceM == null ? '' : ' · à ${distanceLabel(o!.driverDistanceM!)}';
    return MapSheetScreen(
      mapFraction: .34,
      pickup: offer.from,
      dropoff: offer.to,
      gap: 12,
      overlay: [
        IconBtn(LucideIcons.arrowLeft, label: 'Retour', tone: IbTone.floating, onTap: () => Navigator.maybePop(context)),
        if (offer.offerExpiresAt != null) Countdown(offer.offerExpiresAt!, shadow: true, onDone: () => store.expireOffer(offer)),
      ],
      foot: [
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: Cta(
                'Refuser',
                tone: CtaTone.outline,
                onTap: _accepting
                    ? null
                    : () {
                        store.declineOffer(offer).catchError((Object _) {});
                        Navigator.maybePop(context);
                      },
              ),
            ),
            Expanded(flex: 2, child: Cta('Accepter la mission', busy: _accepting, onTap: _accepting ? null : () => _accept(offer))),
          ],
        ),
      ],
      children: [
        _payoutCard(offer.earnings),
        AppCard(
          child: RoutePoints(
            fromLabel: 'Chargement · ${whenLabel(offer.scheduledAt)}$near',
            from: offer.from.name,
            toLabel: o == null ? 'Livraison' : 'Livraison · ${distanceLabel(o.distanceM)} · ${durationLabel(o.durationS)}',
            to: offer.to.name,
          ),
        ),
        if (o != null) ...[
          Row(spacing: 8, children: [_fact('Marchandise', goodsCategory(o.goods)), _fact('Charge', goodsLoad(o.goods))]),
          if (o.options.loading || o.options.unloading || o.goods.isFragile)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: InfoRow(LucideIcons.users, [
                if (o.options.loading) 'Chargement',
                if (o.options.unloading) 'Déchargement',
                if (o.goods.isFragile) 'Fragile',
              ].join(' · ')),
            ),
        ],
        const Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: Lab('Le premier transporteur qui accepte prend la mission.')),
      ],
    );
  }
}

// ───────────── Vers le chargement, puis sur place ─────────────

class LiveLoadingScreen extends StatefulWidget {
  const LiveLoadingScreen({super.key});

  @override
  State<LiveLoadingScreen> createState() => _LiveLoadingScreenState();
}

class _LiveLoadingScreenState extends State<LiveLoadingScreen> {
  final _photos = <String>[];
  bool _tried = false;
  int? _distance;

  Future<void> _arrive() async {
    final store = context.store;
    final at = await currentLatLng();
    if (!mounted) return;
    if (at == null) return toast(context, 'Position introuvable. Active la localisation et réessaie.');
    try {
      await store.arrivePickup(at);
      if (mounted) setState(() => _distance = null);
    } on ApiException catch (e) {
      if (e.code != 'NOT_AT_LOCATION') rethrow;
      if (mounted) setState(() => _distance = distanceOf(e) ?? -1);
    }
  }

  Future<void> _withdraw(AdjustmentDto a) async {
    final store = context.store;
    final ok = await confirm(context, title: 'Retirer cet ajustement ?', text: '${driverAdjustmentLabel(a.type)} · ${money(a.amount)}. Le chargeur n’aura plus à y répondre.', action: 'Retirer');
    if (!ok || !mounted) return;
    try {
      await store.withdrawAdjustment(a);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.userMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final m = store.driving.current;
    if (m == null || m.detail == null) return const _NoMission();
    if (m.status != MissionStatus.toPickup && m.status != MissionStatus.atPickup) return _Moved(m);
    final d = m.detail!;
    final pickupContact = d.pickup.contactName ?? d.shipperName;
    final header = AppCard(
      tone: CardTone.soft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            spacing: 12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Text(d.pickup.address, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)), if (d.pickup.details != null) Lab(d.pickup.details!)],
                ),
              ),
              IconBtn(LucideIcons.navigation, label: 'Lancer l’itinéraire', tone: IbTone.floating, onTap: () => openNavigation(context, m.from, store.navApp)),
            ],
          ),
          _Contact(pickupContact, 'Chargeur', d.pickup.contactPhone ?? d.shipperPhone, missionId: m.id),
        ],
      ),
    );

    if (m.status == MissionStatus.toPickup) {
      return Screen(
        top: TopBar('Vers le chargement', trailing: Tag(m.reference, tone: Tone.neutral)),
        foot: [
          AsyncCta('Je suis arrivé au chargement', action: _arrive),
          LinkBtn('Annuler la mission', onTap: () => context.go(R.tAnnulation)),
        ],
        children: [
          header,
          Row(spacing: 8, children: [_fact('Marchandise', goodsCategory(d.goods)), _fact('Charge', goodsLoad(d.goods))]),
          if (_distance != null)
            _error(context, _distance! < 0 ? 'Tu n’es pas encore au chargement.' : 'Tu es à ${distanceLabel(_distance!)} du chargement. Approche-toi de l’adresse pour confirmer ton arrivée.')
          else
            const InfoRow(LucideIcons.mapPin, 'Ta position confirme ton arrivée : sois devant l’adresse.'),
        ],
      );
    }

    final sent = d.photos.where((p) => p.kind == PhotoKind.pickup).length;
    final enough = sent + _photos.length >= 2;
    final adjustments = d.adjustments.where((a) => a.status != AdjustmentStatus.withdrawn).toList();
    return Screen(
      top: const TopBar('Chargement', trailing: Tag('Sur place')),
      foot: [
        AsyncCta(
          'Chargement terminé, je pars',
          validate: () {
            setState(() => _tried = true);
            return enough;
          },
          action: () async {
            if (_photos.isNotEmpty) {
              await store.addMissionPhotos(PhotoKind.pickup, List.of(_photos));
              if (mounted) setState(_photos.clear);
            }
            final next = await store.departMission();
            if (context.mounted) _next(context, next);
          },
        ),
        LinkBtn('Annuler la mission', onTap: () => context.go(R.tAnnulation)),
      ],
      children: [
        header,
        AppCard(
          child: Column(
            spacing: 18,
            children: [
              CheckStep(const Ck.done(), 'Marchandise à vérifier', '${goodsCategory(d.goods)} · ${goodsLoad(d.goods)}'),
              CheckStep(
                const Ck.n(2),
                'Un écart ? Déclare-le',
                'Surpoids, attente, colis en plus : le chargeur accepte ou refuse.',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    for (final a in adjustments)
                      AppCard(
                        tone: CardTone.soft,
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 4,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              spacing: 8,
                              children: [
                                Flexible(child: Tag('${driverAdjustmentLabel(a.type)} · ${driverAdjustmentState(a.status).$1}', tone: driverAdjustmentState(a.status).$2, height: 22)),
                                Text('+ ${formatNumber(a.amount)}', style: Ts.num()),
                              ],
                            ),
                            Lab(a.shipperRefusalNote == null ? a.note : '${a.note}\nRefus du chargeur : ${a.shipperRefusalNote}'),
                            if (a.status == AdjustmentStatus.pendingShipper) Align(alignment: Alignment.centerLeft, child: TextLink('Retirer', onTap: () => _withdraw(a))),
                          ],
                        ),
                      ),
                    Align(alignment: Alignment.centerLeft, child: Tag('Déclarer un écart', tone: Tone.outline, icon: LucideIcons.plus, height: 32, onTap: () => context.go(R.tAjustement))),
                  ],
                ),
              ),
              CheckStep(
                const Ck.n(3),
                'Photos du chargement',
                'Au moins 2 photos : elles te protègent en cas de litige.',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    if (sent > 0) Lab('$sent ${sent > 1 ? 'photos déjà envoyées' : 'photo déjà envoyée'}'),
                    PhotoStrip(_photos, max: 6, onChanged: () => setState(() {})),
                    if (_tried && !enough) _error(context, 'Prends au moins 2 photos avant de partir.'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ───────────── Ajustement ─────────────

/// Déclaration d'un écart au chargement : type, montant, explication et preuves (1 à 4 photos).
class TAjustementScreen extends StatefulWidget {
  const TAjustementScreen({super.key});

  @override
  State<TAjustementScreen> createState() => _AjustementScreenState();
}

class _AjustementScreenState extends State<TAjustementScreen> {
  static const _types = [AdjustmentType.overweight, AdjustmentType.waiting, AdjustmentType.extraPackages, AdjustmentType.other];
  var _type = AdjustmentType.overweight;
  var _amount = '';
  var _note = '';
  final _photos = <String>[];
  bool _tried = false;

  String? get _amountError => (int.tryParse(_amount) ?? 0) <= 0 ? 'Indique le montant demandé.' : null;
  String? get _noteError => requiredError(_note, 'Explique l’écart en une phrase.');

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    return Screen(
      top: const TopBar('Déclarer un écart'),
      foot: [
        AsyncCta(
          'Envoyer au chargeur',
          validate: () {
            setState(() => _tried = true);
            return _amountError == null && _noteError == null && _photos.isNotEmpty;
          },
          action: () async {
            await store.declareAdjustment(_type, int.parse(_amount), _note, List.of(_photos));
            if (!context.mounted) return;
            toast(context, 'Écart envoyé : le chargeur doit l’accepter avant le solde.');
            Navigator.maybePop(context);
          },
        ),
      ],
      children: [
        const Heading('Un écart avec la demande ?', sub: 'Le chargeur accepte ou refuse dans son app. En cas de refus, ILT arbitre.'),
        Labeled('Type d’écart', child: PillWrap(options: [for (final t in _types) driverAdjustmentLabel(t)], isOn: (o) => o == driverAdjustmentLabel(_type), onPick: (o) => setState(() => _type = _types.firstWhere((t) => driverAdjustmentLabel(t) == o)))),
        IfTextField(
          label: 'Montant demandé',
          suffix: 'FCFA',
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          error: _tried ? _amountError : null,
          onChanged: (v) => setState(() => _amount = v),
        ),
        IfTextField(label: 'Explication', placeholder: 'Ex. : 8,6 t pesées au lieu de 8 t', minLines: 2, error: _tried ? _noteError : null, onChanged: (v) => setState(() => _note = v)),
        Labeled(
          'Preuves (1 à 4 photos)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              PhotoStrip(_photos, max: 4, onChanged: () => setState(() {})),
              if (_tried && _photos.isEmpty) _error(context, 'Ajoute au moins une photo : ticket de pesée, colis en plus…'),
            ],
          ),
        ),
      ],
    );
  }
}

// ───────────── En route, puis arrivé à destination ─────────────

class LiveArrivalScreen extends StatelessWidget {
  const LiveArrivalScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final m = store.driving.current;
    if (m == null || m.detail == null) return const _NoMission();
    final d = m.detail!;
    final status = m.status;
    if (status != MissionStatus.inTransit && status != MissionStatus.atDestination && status != MissionStatus.balancePaid) return _Moved(m);
    final recipient = _Contact(d.recipientName, 'Destinataire · ${d.dropoff.address}', d.recipientPhone);
    final pending = d.adjustments.any((a) => a.status.pending);
    return MapSheetScreen(
      mapFraction: .42,
      pickup: m.from,
      dropoff: m.to,
      progress: missionProgress(status),
      overlay: [
        IconBtn(LucideIcons.arrowLeft, label: 'Retour', tone: IbTone.floating, onTap: () => Navigator.maybePop(context)),
        Tag(missionStage(status), tone: Tone.floating),
      ],
      foot: [
        switch (status) {
          MissionStatus.inTransit => AsyncCta('Je suis arrivé à destination', action: () async {
              final at = await currentLatLng();
              if (!context.mounted) return;
              if (at == null) return toast(context, 'Position introuvable. Active la localisation et réessaie.');
              await store.arriveDestination(at);
            }),
          MissionStatus.atDestination => Cta('Montrer le QR du solde', icon: LucideIcons.qrCode, onTap: () => context.go(R.tSoldeQr)),
          _ => Cta('Passer à la livraison', onTap: () => _next(context, m)),
        },
        if (status == MissionStatus.inTransit)
          IconBtnRow(onNavigate: () => openNavigation(context, m.to, store.navApp))
        else
          LinkBtn('Signaler un problème', onTap: () => context.go(R.tSignalement)),
      ],
      children: switch (status) {
        MissionStatus.inTransit => [
            const Tag('En route vers la livraison', tone: Tone.primary),
            Semantics(header: true, child: Text(d.dropoff.address, style: Ts.h1)),
            AppCard(tone: CardTone.soft, child: RoutePoints(fromLabel: 'Chargement', from: d.pickup.address, toLabel: 'Livraison · ${distanceLabel(d.distanceM)}', to: d.dropoff.address)),
            recipient,
          ],
        MissionStatus.atDestination => [
            const Tag('En attente du solde', tone: Tone.warning),
            Semantics(header: true, child: const Text('Tu es arrivé.\nNe décharge pas encore.', style: Ts.h1)),
            AppCard(
              tone: CardTone.soft,
              child: Row(
                spacing: 12,
                children: [
                  const Ck.now(),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${d.shipperName.split(' ').first} règle le solde${d.balanceAmount == null ? '' : ' · ${money(d.balanceAmount!)}'}', style: Ts.b),
                        Lab(pending ? 'Un écart attend encore sa réponse : le solde sera payable ensuite.' : 'Montre-lui le QR, ou donne-lui le code court. Tu es prévenu ici dès que le paiement est confirmé.'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            recipient,
          ],
        _ => [
            const Tag('Solde payé · tu peux décharger', tone: Tone.success, icon: LucideIcons.circleCheck, height: 32),
            Semantics(header: true, child: const Text('Le solde est réglé.', style: Ts.h1)),
            recipient,
          ],
      },
    );
  }
}

/// Itinéraire et signalement côte à côte, pendant le trajet.
class IconBtnRow extends StatelessWidget {
  const IconBtnRow({super.key, required this.onNavigate});
  final VoidCallback onNavigate;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 16,
        children: [
          LinkBtn('Itinéraire', icon: LucideIcons.navigation, onTap: onNavigate),
          LinkBtn('Signaler un problème', onTap: () => context.go(R.tSignalement)),
        ],
      );
}

// ───────────── QR du solde ─────────────

/// QR et code court du solde, à montrer au chargeur (10 minutes, usage unique).
class SoldeQrScreen extends StatefulWidget {
  const SoldeQrScreen({super.key});

  @override
  State<SoldeQrScreen> createState() => _SoldeQrScreenState();
}

class _SoldeQrScreenState extends State<SoldeQrScreen> {
  PaymentQrDto? _qr;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted || _loading) return;
    final store = context.store;
    if (store.driving.current == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final qr = await store.paymentQr();
      if (mounted) setState(() => _qr = qr);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.userMessage);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final m = store.driving.current;
    if (m == null) return const _NoMission();
    final paid = m.status == MissionStatus.balancePaid;
    final qr = _qr;
    return Screen(
      top: const TopBar('Solde à régler'),
      gap: 16,
      foot: [
        if (paid)
          Cta('Passer à la livraison', onTap: () => _next(context, m))
        else if (_error != null)
          Cta('Réessayer', onTap: _load),
      ],
      children: [
        if (paid) ...[
          const Tag('Solde payé · tu peux décharger', tone: Tone.success, icon: LucideIcons.circleCheck, height: 32),
          const Heading('Paiement confirmé', sub: 'Décharge la marchandise, puis demande le code de livraison au destinataire.'),
        ] else if (_error != null)
          EmptyCard(LucideIcons.qrCode, 'QR indisponible', _error!)
        else if (qr == null)
          const SkeletonList(rows: 3)
        else ...[
          const Heading('Fais scanner ce code', sub: 'Le chargeur scanne le QR ou saisit le code court dans son app, puis paie.'),
          Center(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(kRadius), border: Border.all(color: context.c.line)),
              child: Semantics(label: 'QR du solde', child: QrImageView(data: qr.token, size: 208, backgroundColor: Colors.white)),
            ),
          ),
          Column(
            spacing: 4,
            children: [
              const Lab('Code court'),
              SelectableText(qr.shortCode, style: Ts.num(30).copyWith(letterSpacing: 6)),
            ],
          ),
          Center(child: Amount(formatNumber(qr.amount))),
          Center(child: Countdown(qr.expiresAt, prefix: 'Valable encore', onDone: _load)),
        ],
      ],
    );
  }
}

// ───────────── Livraison par code ─────────────

class LiveDeliveryScreen extends StatefulWidget {
  const LiveDeliveryScreen({super.key});

  @override
  State<LiveDeliveryScreen> createState() => _LiveDeliveryScreenState();
}

class _LiveDeliveryScreenState extends State<LiveDeliveryScreen> {
  final _code = TextEditingController();
  final _photos = <String>[];
  int? _left;
  bool _wrong = false;
  bool _tried = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _deliver(Mission m) async {
    final store = context.store;
    if (_photos.isNotEmpty) {
      await store.addMissionPhotos(PhotoKind.delivery, List.of(_photos));
      if (mounted) setState(_photos.clear);
    }
    try {
      final done = await store.deliverWithCode(_code.text, at: await currentLatLng());
      if (mounted) _next(context, done);
    } on ApiException catch (e) {
      if (e.code != 'INVALID_DELIVERY_CODE' && e.code != 'DELIVERY_CODE_LOCKED') rethrow;
      if (!mounted) return;
      setState(() {
        _left = e.code == 'DELIVERY_CODE_LOCKED' ? 0 : (attemptsLeftOf(e) ?? 0);
        _wrong = true;
        _code.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final m = store.driving.current;
    if (m == null || m.detail == null) return const _NoMission();
    if (m.status != MissionStatus.balancePaid) return _Moved(m);
    final d = m.detail!;
    final left = _left ?? d.deliveryCodeAttemptsLeft;
    final locked = left <= 0;
    final sent = d.photos.where((p) => p.kind == PhotoKind.delivery).length;
    final hasPhoto = sent + _photos.length > 0;
    return Screen(
      top: const TopBar('Livraison'),
      gap: 16,
      foot: [
        AsyncCta(
          'Valider la livraison',
          enabled: _code.text.length == 4 && !locked,
          validate: () {
            setState(() => _tried = true);
            return hasPhoto;
          },
          action: () => _deliver(m),
        ),
        if (locked && store.supportPhone != null) LinkBtn('Appeler l’assistance ILT', icon: LucideIcons.phone, onTap: () => callNumber(context, store.supportPhone!)),
      ],
      children: [
        const Tag('Solde payé · tu peux décharger', tone: Tone.success, icon: LucideIcons.circleCheck, height: 32),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            const Text('Photo de la marchandise livrée', style: Ts.b),
            if (sent > 0) Lab('$sent ${sent > 1 ? 'photos déjà envoyées' : 'photo déjà envoyée'}'),
            PhotoStrip(_photos, onChanged: () => setState(() {})),
            if (_tried && !hasPhoto) _error(context, 'Prends au moins une photo de la marchandise livrée.'),
          ],
        ),
        const Hr(),
        Heading('Le code de livraison', sub: '${d.recipientName.isEmpty ? 'Le destinataire' : d.recipientName} l’a reçu par SMS. Demande-le une fois la marchandise déchargée.'),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: OtpInput(length: 4, large: true, controller: _code, label: 'Code de livraison', onChanged: (_) => setState(() => _wrong = false)),
        ),
        if (locked)
          Semantics(
            liveRegion: true,
            child: Text('Code incorrect trop de fois : la livraison est bloquée. Appelle l’assistance ILT.', textAlign: TextAlign.center, style: Ts.small.copyWith(fontWeight: FontWeight.w600, color: context.c.danger)),
          )
        else if (_wrong)
          Semantics(
            liveRegion: true,
            child: Text('Code incorrect. Il te reste $left ${left > 1 ? 'essais' : 'essai'}.', textAlign: TextAlign.center, style: Ts.small.copyWith(fontWeight: FontWeight.w600, color: context.c.danger)),
          )
        else
          InfoRow(LucideIcons.lock, '$left ${left > 1 ? 'essais possibles' : 'essai possible'} · sinon appelle l’assistance ILT', center: true),
      ],
    );
  }
}

// ───────────── Annulation ─────────────

class TAnnulationScreen extends StatefulWidget {
  const TAnnulationScreen({super.key});

  @override
  State<TAnnulationScreen> createState() => _TAnnulationScreenState();
}

class _TAnnulationScreenState extends State<TAnnulationScreen> {
  String? _reason;
  String _note = '';
  bool _tried = false;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final m = store.driving.current;
    if (m == null) return const _NoMission();
    final atPickup = m.status == MissionStatus.atPickup;
    final needsNote = atPickup || _reason == 'OTHER';
    final noteError = needsNote && _note.trim().isEmpty ? 'Explique en quelques mots ce qui se passe.' : null;
    return Screen(
      top: const TopBar('Annuler la mission'),
      foot: [
        AsyncCta(
          'Annuler la mission',
          tone: CtaTone.dark,
          validate: () {
            setState(() => _tried = true);
            return _reason != null && noteError == null;
          },
          action: () async {
            await store.cancelDriverMission(_reason!, note: _note);
            if (!context.mounted) return;
            toast(context, atPickup ? 'Mission annulée.' : 'Mission annulée : elle repart vers d’autres transporteurs.');
            context.home(Role.transporteur);
          },
        ),
      ],
      children: [
        Heading('Pourquoi annules-tu ?', sub: '${m.reference} · ${m.route}'),
        AppCard(
          tone: CardTone.soft,
          child: InfoRow(
            LucideIcons.info,
            atPickup
                ? 'Tu es au chargement : la mission sera annulée pour le chargeur. Des annulations répétées peuvent suspendre ton compte.'
                : 'La mission repart en recherche d’un autre transporteur. Des annulations répétées peuvent suspendre ton compte.',
          ),
        ),
        Column(
          spacing: 8,
          children: [
            for (final r in driverCancelReasons)
              Opt(
                selected: _reason == r,
                onTap: () => setState(() => _reason = r),
                child: Row(spacing: 12, children: [Rad(_reason == r), Expanded(child: Text(driverCancelLabel(r), style: Ts.b))]),
              ),
            if (_tried && _reason == null) Align(alignment: Alignment.centerLeft, child: _error(context, 'Choisis un motif.')),
          ],
        ),
        IfTextField(
          label: needsNote ? 'Explication' : 'Un mot de plus ? (facultatif)',
          minLines: 2,
          error: _tried ? noteError : null,
          onChanged: (v) => setState(() => _note = v),
        ),
      ],
    );
  }
}

// ───────────── Notation du chargeur ─────────────

class TNotationLiveScreen extends StatefulWidget {
  const TNotationLiveScreen({super.key, this.missionId});
  final String? missionId;

  @override
  State<TNotationLiveScreen> createState() => _TNotationLiveScreenState();
}

class _TNotationLiveScreenState extends State<TNotationLiveScreen> {
  final _picked = <String>{};
  int _note = 5;
  String _comment = '';

  void _leave() {
    context.store.dismissMission();
    context.home(Role.transporteur, tab: 2);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final store = context.store;
    final current = store.driving.current;
    final m = current != null && (widget.missionId == null || current.id == widget.missionId) ? current : null;
    final d = m?.detail;
    final shipper = d?.shipperName ?? 'le chargeur';
    final id = widget.missionId ?? m?.id;
    return Screen(
      padding: const EdgeInsets.fromLTRB(16, 36, 16, 16),
      foot: [
        AsyncCta('Envoyer ma note', enabled: id != null, action: () async {
          await store.rateShipper(id!, _note, reasons: _picked.toList(), comment: _comment);
          if (!context.mounted) return;
          toast(context, 'Merci pour ta note');
          _leave();
        }),
        LinkBtn('Passer', onTap: _leave),
      ],
      children: [
        Column(
          spacing: 8,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle),
              child: Icon(LucideIcons.check, size: 32, color: c.onPrimary),
            ),
            Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(header: true, child: const Text('Livraison validée', textAlign: TextAlign.center, style: Ts.h1))),
            if (m != null) Sub('${m.reference}\n${m.route}', align: TextAlign.center),
          ],
        ),
        if (m != null)
          AppCard(
            tone: CardTone.soft,
            child: Row(
              spacing: 12,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Ta rémunération', style: Ts.b),
                      Lab(d != null && d.adjustmentsPayoutAmount > 0
                          ? '${formatNumber(d.driverPayoutAmount)} + ${formatNumber(d.adjustmentsPayoutAmount)} d’ajustements · créditée sur ton solde'
                          : 'Créditée sur ton solde après la clôture de la mission'),
                    ],
                  ),
                ),
                Text('+ ${formatNumber(m.earnings)}', style: Ts.num(18)),
              ],
            ),
          ),
        AppCard(
          child: Column(
            spacing: 12,
            children: [
              Row(
                spacing: 12,
                children: [
                  Avatar(shipper),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [const Lab('Le chargeur'), Text('Comment était ${shipper.split(' ').first} ?', style: Ts.b)],
                    ),
                  ),
                ],
              ),
              FittedBox(fit: BoxFit.scaleDown, child: RatingInput(value: _note, onChanged: (v) => setState(() => _note = v), label: 'Note du chargeur')),
            ],
          ),
        ),
        PillWrap(
          options: [for (final r in driverRatingReasons) driverRatingLabel(r)],
          isOn: (l) => _picked.contains(driverRatingReasons.firstWhere((r) => driverRatingLabel(r) == l)),
          onPick: (l) {
            final r = driverRatingReasons.firstWhere((r) => driverRatingLabel(r) == l);
            setState(() => _picked.contains(r) ? _picked.remove(r) : _picked.add(r));
          },
        ),
        IfTextField(label: 'Un mot de plus ? (facultatif)', placeholder: 'Ce qui s’est bien ou mal passé…', onChanged: (v) => _comment = v),
      ],
    );
  }
}
