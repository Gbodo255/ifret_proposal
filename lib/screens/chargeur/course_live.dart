import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/backend.dart' show AdjustmentDto, AdjustmentStatus, ApiException, CancellationPreviewDto, DisputeStatus, MissionStatus, PaymentPurpose, shipperCancelReasons;
import '../../data/store.dart';
import '../../routes.dart';
import '../../services/device.dart';
import '../../services/polyline.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand.dart';
import '../../widgets/extras.dart';
import '../../widgets/forms.dart';
import '../../widgets/layout.dart';
import '../../widgets/ui.dart';
import '../chat_entry.dart';
import 'paiement.dart';

// Vie d'une course en mode serveur : suivi en direct, solde, reçus PDF, annulation avec aperçu,
// ajustements, réclamation. Les écrans de démonstration (course.dart) délèguent ici quand
// l'app parle au serveur.

/// Étape d'une course, en clair.
String missionStatusLabel(MissionStatus s) => switch (s) {
      MissionStatus.pendingDeposit => 'Acompte à payer',
      MissionStatus.searching => 'Recherche',
      MissionStatus.awaitingDecision => 'Relais ILT',
      MissionStatus.accepted => 'Transporteur trouvé',
      MissionStatus.toPickup => 'Vers le chargement',
      MissionStatus.atPickup => 'Au chargement',
      MissionStatus.inTransit => 'En route',
      MissionStatus.atDestination => 'Arrivé',
      MissionStatus.balancePaid => 'Solde payé',
      MissionStatus.delivered => 'Livrée',
      MissionStatus.closed => 'Terminée',
      MissionStatus.cancelled => 'Annulée',
      MissionStatus.expired => 'Expirée',
      MissionStatus.disputed => 'Réclamation',
      MissionStatus.unknown => '',
    };

/// Libellé d'une course : statut du serveur s'il est connu, sinon celui de la démonstration.
String courseLabel(Course c) => c.serverStatus == null ? c.status.label : missionStatusLabel(c.serverStatus!);

/// Écran où suivre une course, selon son statut du serveur.
String liveCourseRoute(MissionStatus s) => switch (s) {
      MissionStatus.pendingDeposit || MissionStatus.searching || MissionStatus.awaitingDecision || MissionStatus.unknown => R.cRecherche,
      MissionStatus.accepted || MissionStatus.toPickup || MissionStatus.atPickup || MissionStatus.inTransit || MissionStatus.atDestination || MissionStatus.balancePaid => R.cSuivi,
      _ => R.cRecu,
    };

/// Avancement d'une course du serveur, de 0 à 1 : par étape, affiné par la distance restante.
double liveProgress(Course c) {
  final s = c.serverStatus ?? MissionStatus.unknown;
  if (s.index >= MissionStatus.atDestination.index) return 1;
  return switch (s) {
    MissionStatus.accepted => .04,
    MissionStatus.toPickup => .08,
    MissionStatus.atPickup => .15,
    MissionStatus.inTransit when c.remainingM != null && (c.distanceM ?? 0) > 0 => (1 - c.remainingM! / c.distanceM!).clamp(.2, .97).toDouble(),
    MissionStatus.inTransit => .5,
    _ => 0,
  };
}

String _hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// Charge la course au premier affichage, puis quitte l'écran quand la course change d'étape
/// ([leave] vrai) pour l'écran qui lui correspond.
class MissionFollower extends StatefulWidget {
  const MissionFollower({super.key, required this.courseRef, required this.leave, required this.child});
  final String? courseRef;
  final bool Function(MissionStatus status) leave;
  final Widget child;

  @override
  State<MissionFollower> createState() => _MissionFollowerState();
}

class _MissionFollowerState extends State<MissionFollower> {
  bool _left = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || widget.courseRef == null) return;
      try {
        await context.store.loadCourse(widget.courseRef!);
      } on ApiException catch (e) {
        if (mounted) toast(context, e.userMessage);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // Jamais une autre course que celle suivie : sans elle (pas encore chargée), on ne bouge pas.
    final course = context.store.courseExact(widget.courseRef);
    final status = course?.serverStatus;
    if (course != null && !_left && status != null && widget.leave(status)) {
      _left = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pushReplacementNamed(context, liveCourseRoute(status), arguments: course.id ?? course.ref);
      });
    }
    return widget.child;
  }
}

/// Suivi en direct : position du camion (`mission:location`), étape (`mission:status`),
/// itinéraire du serveur, code de livraison et frais imprévus à valider.
class LiveSuiviScreen extends StatelessWidget {
  const LiveSuiviScreen({super.key, this.courseRef});
  final String? courseRef;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final course = store.course(courseRef);
    final detail = store.detailOf(course);
    final s = course.serverStatus ?? MissionStatus.unknown;
    final progress = liveProgress(course);
    final carrier = course.carrier.isEmpty ? 'Transporteur' : course.carrier;
    final pending = store.pendingAdjustments(course);
    final phone = detail?.driver?.phone;
    final remainingKm = course.remainingM == null ? null : (course.remainingM! / 1000).ceil();
    final eta = course.etaAt;
    final (String title, String? sub) = switch (s) {
      MissionStatus.accepted => ('Transporteur trouvé', '$carrier se prépare à partir vers le chargement.'),
      MissionStatus.toPickup => (eta == null ? 'En route vers le chargement' : 'Au chargement vers ${_hhmm(eta)}', 'Le camion vient chercher ta marchandise.'),
      MissionStatus.atPickup => ('Au chargement', 'Le transporteur vérifie et charge ta marchandise.'),
      MissionStatus.inTransit => (eta == null ? 'En route vers ${course.to.city}' : 'Arrivée vers ${_hhmm(eta)}', null),
      MissionStatus.atDestination => ('Le camion est arrivé', 'Il décharge dès que le solde est payé.'),
      MissionStatus.balancePaid => ('Solde payé', '${course.recipient.split(' ').first} donne le code de livraison au transporteur.'),
      MissionStatus.delivered || MissionStatus.closed => ('Course livrée', 'Code validé · ${course.route}'),
      MissionStatus.disputed => ('Réclamation en cours', 'L’équipe ILT étudie ta réclamation.'),
      MissionStatus.cancelled || MissionStatus.expired => ('Course annulée', null),
      _ => ('Course ${course.ref}', null),
    };
    final cancellable = s == MissionStatus.accepted || s == MissionStatus.toPickup || s == MissionStatus.atPickup;
    final done = s == MissionStatus.delivered || s == MissionStatus.closed || s == MissionStatus.disputed;

    return MissionFollower(
      courseRef: courseRef,
      leave: (s) => s.isLooking || s == MissionStatus.pendingDeposit,
      child: MapSheetScreen(
        mapFraction: .46,
        pickup: course.from,
        dropoff: course.to,
        progress: course.truck == null && s.hasDriver ? progress : null,
        truck: course.truck,
        route: decodePolyline(detail?.routePolyline),
        overlay: [
          IconBtn(LucideIcons.arrowLeft, label: 'Retour', tone: IbTone.floating, onTap: () => Navigator.maybePop(context)),
          Tag(course.ref, tone: Tone.floating),
        ],
        foot: [
          if (pending.isNotEmpty)
            Cta('Valider les frais imprévus', onTap: () => context.go(R.cAjustement, args: course.id))
          else if (s == MissionStatus.atDestination)
            Cta('Payer le solde', onTap: () => context.go(R.cSolde, args: course.id)),
          if (done) ...[
            if (course.rating == null && s != MissionStatus.disputed) Cta('Noter le transporteur', onTap: () => context.go(R.cNotation, args: course.id)),
            LinkBtn('Voir le reçu', onTap: () => context.go(R.cRecu, args: course.id)),
          ] else if (cancellable)
            LinkBtn('Annuler la course', onTap: () => context.go(R.cAnnulation, args: course.id)),
        ],
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    Tag(missionStatusLabel(s)),
                    Semantics(header: true, liveRegion: true, child: Text(title, style: Ts.h1)),
                    if (sub != null) Lab(sub),
                  ],
                ),
              ),
              if (remainingKm != null && s.hasDriver && s.index < MissionStatus.atDestination.index)
                Padding(padding: const EdgeInsets.only(top: 4), child: Lab('$remainingKm km restants', align: TextAlign.right))
              else if (s.hasDriver)
                Padding(padding: const EdgeInsets.only(top: 4), child: Lab('${course.km} km', align: TextAlign.right)),
            ],
          ),
          ProgressBar(progress),
          if (course.carrier.isNotEmpty)
            Row(
              spacing: 12,
              children: [
                Avatar(carrier, verified: true),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [Text(carrier, style: Ts.b), Lab([course.vehicle.short, if (course.plate.isNotEmpty) course.plate].join(' · '))],
                  ),
                ),
                if (phone != null) IconBtn(LucideIcons.phone, label: 'Appeler $carrier', tone: IbTone.outline, onTap: () => callNumber(context, localPhone(phone))),
                IconBtn(LucideIcons.messageCircle, label: 'Écrire à $carrier', tone: IbTone.primary, onTap: () => openMissionChat(context, course.id ?? course.ref)),
              ],
            ),
          if (pending.isNotEmpty)
            AppCard(
              tone: CardTone.yellow,
              onTap: () => context.go(R.cAjustement, args: course.id),
              child: Row(
                spacing: 12,
                children: [
                  const Ic(LucideIcons.triangleAlert, bg: Colors.white),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Frais imprévus à valider', style: Ts.b),
                        Lab('${adjustmentLabel(pending.first.type)} · + ${money(pending.fold(0, (sum, a) => sum + a.amount))}'),
                      ],
                    ),
                  ),
                  const Icon(LucideIcons.chevronRight),
                ],
              ),
            ),
          if (course.deliveryCode != null)
            AppCard(
              tone: CardTone.soft,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [const Text('Code de livraison', style: Ts.b), Lab('${course.recipient.split(' ').first} le donne à la remise, pas avant.')],
                    ),
                  ),
                  Semantics(
                    label: 'Code ${course.deliveryCode!.split('').join(' ')}',
                    child: ExcludeSemantics(child: Row(spacing: 6, children: [for (final digit in course.deliveryCode!.split('')) Dig(digit)])),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Solde à l'arrivée : à distance, ou avec le code court du transporteur.
class LiveSoldeScreen extends StatelessWidget {
  const LiveSoldeScreen({super.key, this.courseRef});
  final String? courseRef;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final course = store.course(courseRef);
    final detail = store.detailOf(course);
    final s = course.serverStatus ?? MissionStatus.unknown;
    final pending = store.pendingAdjustments(course);
    final account = store.accountOf(Role.chargeur);
    final carrier = course.carrier.isEmpty ? 'Le transporteur' : course.carrier.split(' ').first;
    // Payer exige la course exacte (chargée par MissionFollower), pas celle du repli de course().
    final due = store.courseExact(courseRef) != null && s == MissionStatus.atDestination && pending.isEmpty;
    final counted = [...?detail?.adjustments.where((a) => a.status.counts || a.status.pending)];
    return MissionFollower(
      courseRef: courseRef,
      leave: (_) => false,
      child: Screen(
        top: const TopBar('Payer le solde'),
        foot: [
          if (pending.isNotEmpty)
            Cta('Valider les frais imprévus', onTap: () => context.go(R.cAjustement, args: course.id))
          else if (due) ...[
            Cta(
              'Payer ${money(course.balance)}',
              onTap: () => startPay(
                context,
                PayRequest(missionId: course.id!, purpose: PaymentPurpose.balance, amount: course.balance, operator: account.operator, phone: account.phone, label: 'Solde'),
              ),
            ),
            LinkBtn('Payer avec le code du transporteur', icon: LucideIcons.keyRound, onTap: () => context.go(R.cSoldeCode, args: course.id)),
          ] else
            Cta('Suivre la course', tone: CtaTone.outline, onTap: () => Navigator.pushReplacementNamed(context, R.cSuivi, arguments: course.id)),
        ],
        children: [
          AppCard(
            tone: CardTone.yellow,
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(s == MissionStatus.atDestination ? '$carrier est arrivé à ${course.to.city}' : missionStatusLabel(s), style: Ts.small),
                Amount(formatNumber(course.balance), size: 34, unitSize: 15),
                Text(
                  pending.isNotEmpty
                      ? 'Des frais imprévus attendent ta décision avant le paiement.'
                      : (s.index > MissionStatus.atDestination.index ? 'Solde déjà payé.' : 'Il décharge dès que ton paiement est confirmé.'),
                  style: Ts.small,
                ),
              ],
            ),
          ),
          AppCard(
            child: Column(
              spacing: 12,
              children: [
                Kv('Prix de la course', formatNumber(course.price), muted: false),
                for (final a in counted)
                  Kv(adjustmentLabel(a.type), '+ ${formatNumber(a.amount)}', muted: false, badge: Tag(adjustmentState(a.status), tone: Tone.warning, height: 20), sub: a.note.isEmpty ? null : a.note),
                Kv('Acompte déjà payé', '− ${formatNumber(course.deposit)}', muted: false),
                const Hr(),
                Kv('Reste à payer', money(course.balance), total: true),
              ],
            ),
          ),
          AppCard(
            tone: CardTone.soft,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Li(
              icon: LucideIcons.smartphone,
              iconBg: context.c.primary,
              title: mobileMoney[account.operator] ?? account.operator,
              subtitle: '+229 ${formatPhone(account.phone)}',
              padding: EdgeInsets.zero,
              trailing: TextLink('Changer', onTap: () => context.go(R.comptes, args: Role.chargeur)),
            ),
          ),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: InfoRow(LucideIcons.info, kKkiapayFees)),
        ],
      ),
    );
  }
}

/// Frais imprévus déclarés par le transporteur : accepter, ou refuser avec un motif (ILT arbitre).
class AjustementScreen extends StatelessWidget {
  const AjustementScreen({super.key, this.courseRef});
  final String? courseRef;

  Future<void> _refuse(BuildContext context, Course course, AdjustmentDto a) async {
    final store = context.store;
    var note = '';
    final sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
        child: SafeArea(
          child: StatefulBuilder(
            builder: (sheet, setSheet) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                const Text('Pourquoi refuses-tu ?', style: Ts.h2),
                const Lab('L’équipe ILT examine ton refus et celui du transporteur, puis décide.'),
                IfTextField(label: 'Ton motif', placeholder: 'Le poids déclaré était correct…', minLines: 3, onChanged: (v) => setSheet(() => note = v)),
                AsyncCta(
                  'Envoyer le refus',
                  enabled: note.trim().isNotEmpty,
                  action: () async {
                    await store.refuseAdjustment(course, a, note);
                    if (sheet.mounted) Navigator.pop(sheet, true);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (sent == true && context.mounted) toast(context, 'Refus envoyé. ILT tranche et te prévient.');
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final course = store.course(courseRef);
    final all = [...?store.detailOf(course)?.adjustments];
    final pending = all.where((a) => a.status == AdjustmentStatus.pendingShipper).toList();
    return MissionFollower(
      courseRef: courseRef,
      leave: (_) => false,
      child: Screen(
        top: const TopBar('Frais imprévus'),
        gap: 14,
        children: [
          Heading(
            pending.isEmpty ? 'Rien à valider' : 'Le transporteur signale des frais',
            sub: pending.isEmpty ? 'Tous les frais imprévus de ${course.ref} ont été traités.' : 'Accepte-les pour qu’ils s’ajoutent au solde, ou refuse-les : ILT arbitre.',
          ),
          for (final a in all)
            AppCard(
              tone: a.status == AdjustmentStatus.pendingShipper ? CardTone.yellow : CardTone.outline,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  Row(
                    spacing: 12,
                    children: [
                      Expanded(child: Text(adjustmentLabel(a.type), style: Ts.b)),
                      Tag(adjustmentState(a.status), tone: a.status == AdjustmentStatus.pendingShipper ? Tone.dark : Tone.neutral, height: 22),
                    ],
                  ),
                  Text('+ ${money(a.amount)}', style: Ts.num(22)),
                  if (a.note.isNotEmpty) Lab('« ${a.note} »'),
                  if (a.photos.isNotEmpty) Lab('${a.photos.length} photo${a.photos.length > 1 ? 's' : ''} jointe${a.photos.length > 1 ? 's' : ''} par le transporteur'),
                  if (a.shipperRefusalNote != null) Lab('Ton refus : ${a.shipperRefusalNote}'),
                  if (a.arbitrationNote != null) Lab('Décision ILT : ${a.arbitrationNote}'),
                  if (a.status == AdjustmentStatus.pendingShipper)
                    Row(
                      spacing: 8,
                      children: [
                        Expanded(child: Cta('Refuser', tone: CtaTone.outline, height: 44, fontSize: 14, onTap: () => _refuse(context, course, a))),
                        Expanded(
                          child: AsyncCta(
                            'Accepter',
                            action: () async {
                              await store.acceptAdjustment(course, a);
                              if (context.mounted) toast(context, '${money(a.amount)} ajoutés au solde.');
                            },
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: InfoRow(LucideIcons.info, 'Le solde ne peut pas être payé tant que des frais attendent ta décision.')),
        ],
      ),
    );
  }
}

/// Reçu d'une course : montants du serveur et reçus PDF officiels (acompte, solde).
class LiveRecuScreen extends StatelessWidget {
  const LiveRecuScreen({super.key, this.courseRef});
  final String? courseRef;

  Future<void> _open(BuildContext context, Course course, String kind) async {
    final url = await context.store.receiptUrl(course, kind);
    if (inTest || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!opened) messenger.showSnackBar(const SnackBar(content: Text('Impossible d’ouvrir le reçu. Réessaie dans un instant.')));
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final course = store.course(courseRef);
    final detail = store.detailOf(course);
    final s = course.serverStatus ?? MissionStatus.unknown;
    final depositPaid = detail?.amounts.depositStatus == 'SUCCEEDED' || (s.index >= MissionStatus.searching.index && s != MissionStatus.cancelled && s != MissionStatus.expired && s != MissionStatus.unknown);
    final balancePaid = detail?.timeline.balancePaidAt != null || s == MissionStatus.balancePaid || s == MissionStatus.delivered || s == MissionStatus.closed;
    final cancelled = s == MissionStatus.cancelled || s == MissionStatus.expired;
    final retained = detail?.cancellation?.retainedAmount ?? 0;
    final paid = cancelled ? retained : (balancePaid ? course.total : (depositPaid ? course.deposit : 0));
    final deliveredAt = detail?.timeline.deliveredAt;
    final canClaim = deliveredAt != null && DateTime.now().difference(deliveredAt) < const Duration(hours: 48) && (s == MissionStatus.delivered || s == MissionStatus.closed);
    final operator = mobileMoney[course.operator] ?? course.operator;
    return MissionFollower(
      courseRef: courseRef,
      leave: (_) => false,
      child: Screen(
        top: const TopBar('Reçu'),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        gap: 12,
        foot: [
          if (balancePaid) AsyncCta('Reçu du solde (PDF)', icon: LucideIcons.download, action: () => _open(context, course, 'BALANCE')),
          if (depositPaid || cancelled) AsyncCta('Reçu de l’acompte (PDF)', icon: LucideIcons.fileDown, tone: balancePaid ? CtaTone.outline : CtaTone.primary, action: () => _open(context, course, 'DEPOSIT')),
          if (canClaim) LinkBtn('Faire une réclamation', icon: LucideIcons.shieldAlert, onTap: () => context.go(R.cReclamation, args: course.id)),
          if (s == MissionStatus.disputed) LinkBtn('Voir ma réclamation', onTap: () => context.go(R.cReclamation, args: course.id)),
        ],
        children: [
          AppCard(
            tone: CardTone.yellow,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 2,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [Flexible(child: Text('Reçu ${course.ref}', style: Ts.small)), Tag(missionStatusLabel(s), tone: Tone.dark)],
                ),
                Amount(formatNumber(paid)),
                Text(
                  cancelled
                      ? (retained > 0 ? 'Course annulée · frais d’annulation retenus' : 'Course annulée · acompte remboursé')
                      : (balancePaid ? 'Payé en deux fois par Mobile Money · ${course.date}' : (depositPaid ? 'Acompte payé par $operator · ${course.date}' : 'Acompte en attente')),
                  style: Ts.small,
                ),
              ],
            ),
          ),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                RoutePoints(fromLabel: 'Chargement', from: course.from.name, toLabel: 'Livraison · ${course.km} km', to: course.to.name),
                if (course.carrier.isNotEmpty) ...[
                  const Hr(),
                  Row(
                    spacing: 12,
                    children: [
                      Avatar(course.carrier, size: 32, verified: true),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [Text(course.carrier, style: Ts.b), Lab([course.vehicle.short, course.plate, if (course.cargo.isNotEmpty) course.cargo].where((t) => t.isNotEmpty).join(' · '))],
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          AppCard(
            child: Column(
              spacing: 10,
              children: [
                Kv('Prix de la course', formatNumber(course.price)),
                if (course.adjustment > 0) Kv('Frais imprévus', '+ ${formatNumber(course.adjustment)}'),
                const Hr(),
                Kv('Acompte', formatNumber(course.deposit)),
                if (balancePaid) Kv('Solde', formatNumber(course.balance)),
                if (cancelled && detail?.cancellation != null) Kv('Retenu à l’annulation', formatNumber(retained)),
                const Hr(),
                Kv('Total payé', money(paid), total: true),
              ],
            ),
          ),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: Lab('Montants hors frais KKiaPay, payés en sus par le chargeur.')),
        ],
      ),
    );
  }
}

/// Annulation : le serveur dit ce qu'elle coûte, puis on annule avec un motif.
class LiveAnnulationScreen extends StatefulWidget {
  const LiveAnnulationScreen({super.key, this.courseRef});
  final String? courseRef;

  @override
  State<LiveAnnulationScreen> createState() => _LiveAnnulationScreenState();
}

class _LiveAnnulationScreenState extends State<LiveAnnulationScreen> {
  late Future<CancellationPreviewDto> _preview;
  int _reason = 0;
  String _note = '';
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  void _load() => _preview = context.store.cancellationPreview(context.store.course(widget.courseRef));

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final course = store.course(widget.courseRef);
    return FutureBuilder<CancellationPreviewDto>(
      future: _preview,
      builder: (context, snap) {
        final p = snap.data;
        if (p == null) {
          return Screen(
            top: const TopBar('Annulation', close: true),
            foot: [if (snap.hasError) Cta('Réessayer', onTap: () => setState(_load))],
            children: [
              if (snap.hasError)
                Heading('Impossible de calculer l’annulation', sub: snap.error is ApiException ? (snap.error as ApiException).userMessage : 'Réessaie dans un instant.')
              else
                const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator())),
            ],
          );
        }
        return Screen(
          top: const TopBar('Annulation', close: true),
          foot: [
            AsyncCta(
              p.free ? 'Annuler gratuitement' : 'Confirmer l’annulation',
              tone: CtaTone.dark,
              enabled: p.cancellable,
              action: () async {
                await store.cancelCourse(course, shipperCancelReasons[_reason], note: _note);
                if (!context.mounted) return;
                toast(context, p.refundAmount > 0 ? 'Course annulée. ${money(p.refundAmount)} remboursés sur ton Mobile Money.' : 'Course annulée.');
                context.home(Role.chargeur);
              },
            ),
            LinkBtn('Garder ma course', onTap: () => Navigator.maybePop(context)),
          ],
          children: [
            Heading(
              p.cancellable ? 'Annuler ta course ?' : 'Annulation impossible',
              sub: !p.cancellable
                  ? 'À cette étape, la course ne peut plus être annulée depuis l’app. Contacte l’assistance ILT.'
                  : (p.free
                      ? (course.serverStatus == MissionStatus.awaitingDecision
                          ? 'L’équipe ILT cherche encore un transporteur : l’annulation est gratuite, ton acompte est remboursé en entier.'
                          : 'Aucun transporteur n’est encore engagé : l’annulation est gratuite.')
                      : 'Un transporteur est déjà engagé : ${money(p.retainedAmount)} de l’acompte sont retenus.'),
            ),
            AppCard(
              tone: CardTone.soft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 10,
                children: [
                  Kv('Acompte payé', formatNumber(p.depositPaid)),
                  Kv('Frais d’annulation', formatNumber(p.retainedAmount)),
                  const Hr(),
                  Kv('Remboursement', money(p.refundAmount), total: true),
                  const Lab('Remboursé sur ton compte Mobile Money. Les frais KKiaPay payés ne sont pas remboursés.'),
                ],
              ),
            ),
            if (p.cancellable) ...[
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  const Text('Pourquoi annules-tu ?', style: Ts.b),
                  PillWrap(options: shipperCancelLabels, isOn: (r) => shipperCancelLabels.indexOf(r) == _reason, onPick: (r) => setState(() => _reason = shipperCancelLabels.indexOf(r))),
                ],
              ),
              IfTextField(label: 'Un mot de plus ? (facultatif)', placeholder: 'Précise si besoin', minLines: 2, onChanged: (v) => _note = v),
            ],
          ],
        );
      },
    );
  }
}

/// Réclamation sur une course livrée (48 h) et suivi des réclamations ouvertes.
class ReclamationScreen extends StatefulWidget {
  const ReclamationScreen({super.key, this.courseRef});
  final String? courseRef;

  @override
  State<ReclamationScreen> createState() => _ReclamationScreenState();
}

class _ReclamationScreenState extends State<ReclamationScreen> {
  String _text = '';
  bool _tried = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final store = context.store;
      try {
        await store.loadDisputes(store.course(widget.courseRef));
      } on ApiException catch (e) {
        if (mounted) toast(context, e.userMessage);
      }
    });
  }

  static String _state(DisputeStatus s) => switch (s) {
        DisputeStatus.open => 'Ouverte',
        DisputeStatus.awaitingInfo => 'Infos demandées',
        DisputeStatus.resolved => 'Traitée',
        DisputeStatus.unknown => '',
      };

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final course = store.course(widget.courseRef);
    final disputes = store.shipping.disputes[course.id] ?? const [];
    final open = disputes.any((d) => d.status != DisputeStatus.resolved);
    final error = _text.trim().length < 10 ? 'Décris le problème en quelques mots (10 caractères au moins).' : null;
    return Screen(
      top: const TopBar('Réclamation'),
      foot: [
        if (!open)
          AsyncCta(
            'Envoyer ma réclamation',
            validate: () {
              setState(() => _tried = true);
              return error == null;
            },
            action: () async {
              final d = await store.openDispute(course, _text);
              if (!context.mounted) return;
              toast(context, 'Réclamation ${d?.reference ?? ''} envoyée. L’équipe ILT te répond vite.');
              Navigator.maybePop(context);
            },
          ),
      ],
      children: [
        Heading(open ? 'Réclamation en cours' : 'Un problème avec ${course.ref} ?', sub: open ? 'L’équipe ILT étudie ta réclamation et te prévient de sa décision.' : 'Tu as 48 h après la livraison pour le signaler. L’équipe ILT étudie chaque réclamation.'),
        for (final d in disputes)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Row(children: [Expanded(child: Text(d.reference, style: Ts.b)), Tag(_state(d.status), tone: Tone.neutral, height: 22)]),
                Lab(d.description),
                if (d.refundAmount != null && d.refundAmount! > 0) Lab('Remboursement décidé : ${money(d.refundAmount!)}'),
              ],
            ),
          ),
        if (!open)
          IfTextField(
            label: 'Ce qui s’est passé',
            placeholder: 'Deux cartons sont arrivés écrasés…',
            minLines: 5,
            error: _tried ? error : null,
            onChanged: (v) => setState(() => _text = v),
          ),
      ],
    );
  }
}

/// Lien direct vers une course (notification, push) : charge la course, puis ouvre l'écran de son étape.
class CourseEntryScreen extends StatefulWidget {
  const CourseEntryScreen({super.key, this.missionId});
  final String? missionId;

  @override
  State<CourseEntryScreen> createState() => _CourseEntryScreenState();
}

class _CourseEntryScreenState extends State<CourseEntryScreen> {
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  Future<void> _open() async {
    final store = context.store;
    setState(() => _error = null);
    try {
      final c = await store.loadCourse(widget.missionId ?? '');
      if (!mounted) return;
      final route = c.serverStatus == null
          ? switch (c.status) { CourseStatus.searching => R.cRecherche, CourseStatus.enRoute || CourseStatus.arrived => R.cSuivi, _ => R.cRecu }
          : liveCourseRoute(c.serverStatus!);
      Navigator.pushReplacementNamed(context, route, arguments: c.id ?? c.ref);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) => Screen(
        top: const TopBar('Course'),
        foot: [if (_error != null) Cta('Réessayer', onTap: _open)],
        children: [
          if (_error != null)
            Heading('Course introuvable', sub: _error!.userMessage)
          else
            const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator())),
        ],
      );
}
