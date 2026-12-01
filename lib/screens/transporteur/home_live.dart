import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/backend.dart';
import '../../data/store.dart';
import '../../routes.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand.dart';
import '../../widgets/extras.dart';
import '../../widgets/forms.dart';
import '../../widgets/layout.dart';
import '../../widgets/ui.dart';
import 'labels.dart';

// Onglets du transporteur en mode serveur (accueil, missions, gains), retrait et relevé.

/// Passe en ligne ou hors ligne ; un refus du serveur montre ses motifs en clair.
Future<void> toggleAvailability(BuildContext context) async {
  final store = context.store;
  final wanted = !store.online;
  try {
    await store.setOnline(wanted);
    if (context.mounted) toast(context, wanted ? 'Tu es en ligne : les missions proches arrivent ici.' : 'Tu es hors ligne : tu ne reçois plus de mission.');
  } on ApiException catch (e) {
    if (!context.mounted) return;
    if (e.code == 'DRIVER_NOT_ELIGIBLE') return showIneligible(context, store.driving.reasons);
    toast(context, e.status == 409 ? 'Termine d’abord ta mission en cours.' : e.userMessage);
  }
}

/// Feuille basse : pourquoi le transporteur ne peut pas passer en ligne.
void showIneligible(BuildContext context, List<String> reasons) => showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              const Text('Tu ne peux pas encore passer en ligne', style: Ts.h2),
              for (final r in reasons.isEmpty ? const ['UNKNOWN'] : reasons) InfoRow(LucideIcons.circleAlert, eligibilityReason(r)),
              const Lab('Mets ton dossier à jour : ILT vérifie les pièces sous 24 à 48 h.'),
              Cta('Voir mon dossier', tone: CtaTone.dark, height: 46, onTap: () {
                Navigator.pop(context);
                context.go(R.tDossier, args: true);
              }),
            ],
          ),
        ),
      ),
    );

/// Carte jaune de la mission en cours.
class LiveActiveMission extends StatelessWidget {
  const LiveActiveMission({super.key});

  @override
  Widget build(BuildContext context) {
    final m = context.store.driving.current!;
    final d = m.detail;
    return AppCard(
      tone: CardTone.yellow,
      onTap: () => context.go(liveMissionRoute(m.status)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: 8,
            children: [Tag(missionStage(m.status), tone: Tone.dark), Flexible(child: Text(m.reference, style: Ts.small, overflow: TextOverflow.ellipsis))],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Mission en cours', style: Ts.small),
                    Text(m.route, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, height: 26 / 20, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [const Text('Rémunération', style: Ts.lab), Text(formatNumber(m.earnings), style: Ts.num(18))]),
            ],
          ),
          Track(missionProgress(m.status)),
          if (d != null) Text('${goodsCategory(d.goods)} · ${goodsLoad(d.goods)}', style: Ts.small),
        ],
      ),
    );
  }
}

/// Offre reçue, sur l'accueil.
class _OfferCard extends StatelessWidget {
  const _OfferCard(this.offer);
  final Mission offer;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final o = offer.offer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        SectionHeader('Nouvelle mission', trailing: offer.offerExpiresAt == null ? const SizedBox() : Countdown(offer.offerExpiresAt!, onDone: () => store.expireOffer(offer))),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [const Lab('Ta rémunération'), Text(money(offer.earnings), style: Ts.num(24).copyWith(height: 30 / 24))],
                    ),
                  ),
                  if (o?.driverDistanceM != null) Tag('À ${distanceLabel(o!.driverDistanceM!)}', tone: Tone.neutral),
                ],
              ),
              RoutePoints(
                fromLabel: 'Chargement · ${whenLabel(offer.scheduledAt)}',
                from: offer.from.name,
                toLabel: o == null ? 'Livraison' : 'Livraison · ${distanceLabel(o.distanceM)} · ${goodsCategory(o.goods).toLowerCase()}, ${goodsLoad(o.goods)}',
                to: offer.to.name,
              ),
              Row(
                spacing: 8,
                children: [
                  Expanded(child: Cta('Refuser', tone: CtaTone.outline, height: 46, onTap: () => store.declineOffer(offer).catchError((Object _) {}))),
                  Expanded(flex: 2, child: Cta('Voir la mission', height: 46, onTap: () => context.go(R.tMission, args: offer.dispatchId))),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class LiveAccueil extends StatelessWidget {
  const LiveAccueil({super.key, required this.onTab});
  final ValueChanged<int> onTab;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final driving = store.driving;
    final online = store.online;
    final unread = store.unreadNotifs(Role.transporteur);
    final earnings = driving.balance?.earnings;
    return ScreenBody(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      top: SizedBox(
        height: 60,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            spacing: 10,
            children: [
              Avatar(store.transporteur.name.isEmpty ? '?' : store.transporteur.name, size: 32, verified: true),
              Expanded(child: Text(store.transporteur.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
              Semantics(
                toggled: online,
                child: Tag(online ? 'En ligne' : 'Hors ligne', tone: online ? Tone.success : Tone.neutral, led: true, height: 36, onTap: () => toggleAvailability(context)),
              ),
              IconBtn(LucideIcons.bell, label: unread > 0 ? 'Notifications, $unread nouvelles' : 'Notifications', tone: IbTone.outline, dot: unread > 0, onTap: () => context.go(R.tNotifications)),
            ],
          ),
        ),
      ),
      children: [
        AppCard(
          tone: CardTone.yellow,
          onTap: () => onTab(2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Gagné ces 7 derniers jours', style: Ts.small),
                  ExcludeSemantics(child: IconBtn(LucideIcons.arrowRight, label: '', tone: IbTone.dark, size: 36, iconSize: 18)),
                ],
              ),
              Amount(formatNumber(earnings?.total ?? 0), size: 34),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    Chip2('${earnings?.missionsCount ?? 0} ${(earnings?.missionsCount ?? 0) > 1 ? 'courses' : 'course'}', icon: LucideIcons.truck),
                    if (driving.balance != null) Chip2('Solde ${formatNumber(driving.balance!.balance)}', icon: LucideIcons.wallet),
                  ],
                ),
              ),
            ],
          ),
        ),
        QuickActions([
          (LucideIcons.route, 'Missions', () => onTab(1)),
          (LucideIcons.coins, 'Gains', () => onTab(2)),
          (LucideIcons.fileText, 'Dossier', () => context.go(R.tDossier, args: true)),
          (LucideIcons.headset, 'Aide', () => context.go(R.tAide)),
        ]),
        if (!driving.eligible && !driving.inProgress)
          AppCard(
            tone: CardTone.soft,
            onTap: () => showIneligible(context, driving.reasons),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                const Text('Tu ne peux pas encore passer en ligne', style: Ts.b),
                for (final r in driving.reasons) InfoRow(LucideIcons.circleAlert, eligibilityReason(r)),
              ],
            ),
          ),
        if (driving.inProgress)
          const LiveActiveMission()
        else if (!online)
          const EmptyCard(LucideIcons.power, 'Tu es hors ligne', 'Passe en ligne pour recevoir des missions près de toi.')
        else if (driving.offers.isEmpty)
          const EmptyCard(LucideIcons.route, 'Aucune mission pour l’instant', 'On te prévient dès qu’une mission arrive près de toi.')
        else ...[
          for (final o in driving.offers) _OfferCard(o),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: Lab('Le premier transporteur qui accepte prend la mission.')),
        ],
        if (!driving.inProgress && driving.upcoming.isNotEmpty) ...[
          const SectionHeader('Missions programmées', trailing: SizedBox()),
          for (final m in driving.upcoming) _MissionLi(m),
        ],
      ],
    );
  }
}

class _MissionLi extends StatelessWidget {
  const _MissionLi(this.m);
  final Mission m;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final done = m.status == MissionStatus.delivered || m.status == MissionStatus.closed;
    return Li(
      icon: LucideIcons.truck,
      title: m.route,
      subtitle: '${m.reference} · ${m.scheduledAt != null && !done ? whenLabel(m.scheduledAt) : missionStage(m.status)}',
      trailing: AmountState(formatNumber(m.earnings), missionStage(m.status), tone: done ? Tone.success : (m.status.isFinal ? Tone.neutral : Tone.primary)),
      onTap: () async {
        if (m.status.hasDriver) {
          try {
            final opened = await store.openMission(m.id);
            if (context.mounted) context.go(liveMissionRoute(opened.status));
          } on ApiException catch (e) {
            if (context.mounted) toast(context, e.userMessage);
          }
          return;
        }
        _showMission(context, m);
      },
    );
  }
}

void _showMission(BuildContext context, Mission m) => showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Text(m.route, style: Ts.h2),
              Kv('Mission', m.reference),
              Kv('Étape', missionStage(m.status)),
              Kv('Rémunération', money(m.earnings)),
              const Hr(),
              const Lab('Les gains sont crédités sur ton solde à la clôture de la mission. Retire-les depuis l’onglet Gains.'),
              Cta('Fermer', tone: CtaTone.dark, height: 46, onTap: () => Navigator.pop(context)),
            ],
          ),
        ),
      ),
    );

class LiveMissions extends StatefulWidget {
  const LiveMissions({super.key});

  @override
  State<LiveMissions> createState() => _LiveMissionsState();
}

class _LiveMissionsState extends State<LiveMissions> {
  int _filter = 0;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final d = store.driving;
    final current = d.inProgress ? 1 : 0;
    final labels = ['En cours · $current', 'À venir · ${d.upcoming.length}', 'Terminées · ${d.doneTotal}'];
    return ScreenBody(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      top: TabHeader('Mes missions', trailing: IconBtn(LucideIcons.refreshCw, label: 'Actualiser', tone: IbTone.outline, onTap: () => store.loadMissions().catchError((Object _) {}))),
      children: [
        PillWrap(options: labels, isOn: (l) => labels.indexOf(l) == _filter, onPick: (l) => setState(() => _filter = labels.indexOf(l))),
        switch (_filter) {
          0 => d.inProgress ? const LiveActiveMission() : const EmptyCard(LucideIcons.truck, 'Aucune mission en cours', 'Accepte une mission depuis l’accueil pour la voir ici.'),
          1 => d.upcoming.isEmpty
              ? const EmptyCard(LucideIcons.calendar, 'Aucune mission programmée', 'Les missions acceptées pour plus tard apparaissent ici.')
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final m in d.upcoming) _MissionLi(m)]),
          _ => d.done.isEmpty
              ? const EmptyCard(LucideIcons.packageCheck, 'Aucune mission terminée', 'Tes missions livrées apparaissent ici.')
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final m in d.done) _MissionLi(m)]),
        },
      ],
    );
  }
}

// ───────────── Gains ─────────────

/// Une barre du graphique : libellé court, montant, mise en avant.
typedef _Bar = (String label, int amount, bool highlight);

List<_Bar> _bars(EarningsDto e, DateTime from, DateTime to) {
  final byKey = {for (final p in e.byPeriod) p.period.substring(0, math.min(10, p.period.length)): p.amount};
  if (e.groupBy == 'day' && to.difference(from).inDays <= 13) {
    final days = [for (var d = DateUtils.dateOnly(from); !d.isAfter(to); d = d.add(const Duration(days: 1))) d];
    String key(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    return [for (final d in days) (weekdayInitial(d), byKey[key(d)] ?? 0, DateUtils.isSameDay(d, to))];
  }
  final periods = e.byPeriod.length > 8 ? e.byPeriod.sublist(e.byPeriod.length - 8) : e.byPeriod;
  return [
    for (final (i, p) in periods.indexed)
      (switch (e.groupBy) {
        'month' => monthShort(int.tryParse(p.period.length >= 7 ? p.period.substring(5, 7) : '') ?? 1),
        _ => DateTime.tryParse(p.period) == null ? p.period : shortDate(DateTime.parse(p.period)),
      }, p.amount, i == periods.length - 1),
  ];
}

class LiveGains extends StatefulWidget {
  const LiveGains({super.key});

  @override
  State<LiveGains> createState() => _LiveGainsState();
}

class _LiveGainsState extends State<LiveGains> {
  DateTimeRange? _range;

  DateTimeRange get _period {
    final today = DateUtils.dateOnly(DateTime.now());
    return _range ?? DateTimeRange(start: today.subtract(const Duration(days: 6)), end: today);
  }

  Future<void> _pick() async {
    final store = context.store;
    final now = DateTime.now();
    final picked = await showDateRangePicker(context: context, firstDate: DateTime(now.year - 1), lastDate: now, initialDateRange: _period, helpText: 'Période des gains');
    if (picked == null || !mounted) return;
    setState(() => _range = picked);
    final days = picked.end.difference(picked.start).inDays;
    try {
      await store.loadEarnings(from: picked.start, to: picked.end.add(const Duration(days: 1)), groupBy: days > 120 ? 'month' : (days > 31 ? 'week' : 'day'));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.userMessage);
    }
  }

  void _showPayout(PayoutDto p) {
    final store = context.store;
    final (state, _) = payoutState(p.status);
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Text('Retrait ${p.reference}', style: Ts.h2),
              Kv('Montant', money(p.amount)),
              if (p.fee > 0) Kv('Frais', money(p.fee)),
              Kv('Vers', '${mobileMoney[p.operator.toLowerCase()] ?? p.operator} · ${formatPhone(localPhone(p.payoutPhone))}'),
              Kv('État', state),
              if (p.rejectionReason != null || p.failureReason != null) Lab(p.rejectionReason ?? p.failureReason!),
              const Hr(),
              const Lab('Les retraits sont versés par l’équipe Finance ILT sur ton compte Mobile Money, en général sous 24 h ouvrées.'),
              if (p.status.cancellable)
                AsyncCta('Annuler ce retrait', tone: CtaTone.outline, action: () async {
                  await store.cancelPayout(p);
                  if (sheet.mounted) Navigator.pop(sheet);
                }),
              Cta('Fermer', tone: CtaTone.dark, height: 46, onTap: () => Navigator.pop(sheet)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final l10n = MaterialLocalizations.of(context);
    final b = store.driving.balance;
    final period = _period;
    final bars = b == null ? const <_Bar>[] : _bars(b.earnings, period.start, period.end);
    final top = bars.fold(0, (m, bar) => math.max(m, bar.$2));
    return ScreenBody(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      top: TabHeader(
        'Mes gains',
        trailing: Tag('${l10n.formatShortMonthDay(period.start)} – ${l10n.formatShortMonthDay(period.end)}', tone: Tone.outline, icon: LucideIcons.calendar, height: 36, onTap: _pick),
      ),
      children: [
        AppCard(
          tone: CardTone.yellow,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(_range == null ? 'Gagné ces 7 derniers jours' : 'Gagné sur la période', style: Ts.small),
              Amount(formatNumber(b?.earnings.total ?? 0)),
              Text('${b?.earnings.missionsCount ?? 0} ${(b?.earnings.missionsCount ?? 0) > 1 ? 'missions' : 'mission'}', style: Ts.small),
              if (bars.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Semantics(
                    label: 'Gains par période : ${bars.map((bar) => '${bar.$1} ${formatNumber(bar.$2)}').join(', ')}',
                    child: ExcludeSemantics(
                      child: SizedBox(
                        height: 76,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          spacing: 8,
                          children: [
                            for (final (i, (label, amount, highlight)) in bars.indexed)
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  spacing: 4,
                                  children: [
                                    TweenAnimationBuilder<double>(
                                      tween: Tween(begin: context.reduceMotion ? 1 : 0, end: 1),
                                      duration: Duration(milliseconds: 420 + i * 50),
                                      curve: kEase,
                                      builder: (context, t, _) => Container(
                                        width: 28,
                                        height: top == 0 || amount == 0 ? 4 : 4 + 50 * amount / top * t,
                                        decoration: BoxDecoration(color: highlight ? const Color(0xFF1E1E1E) : const Color(0x381E1E1E), borderRadius: BorderRadius.circular(6)),
                                      ),
                                    ),
                                    Text(label, maxLines: 1, overflow: TextOverflow.clip, style: const TextStyle(fontSize: 11, height: 14 / 11, fontWeight: FontWeight.w600)),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [const Lab('Solde retirable'), Amount(formatNumber(b?.balance ?? 0), size: 26)],
                    ),
                  ),
                  if ((b?.pendingPayoutsAmount ?? 0) > 0) Tag('${formatNumber(b!.pendingPayoutsAmount)} en cours', tone: Tone.neutral),
                ],
              ),
              Row(
                spacing: 8,
                children: [
                  Expanded(child: Cta('Relevé', tone: CtaTone.outline, height: 46, onTap: () => context.go(R.tReleve))),
                  Expanded(child: Cta('Retirer', height: 46, onTap: () => context.go(R.tRetrait))),
                ],
              ),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SectionHeader('Retraits', trailing: SizedBox()),
            if (store.driving.payouts.isEmpty) const Lab('Aucun retrait pour l’instant.'),
            for (final p in store.driving.payouts.take(6))
              Li(
                icon: LucideIcons.banknote,
                title: 'Retrait ${p.reference}',
                subtitle: '${shortDate(p.createdAt)} · ${mobileMoney[p.operator.toLowerCase()] ?? p.operator}',
                trailing: AmountState(formatNumber(p.amount), payoutState(p.status).$1, tone: payoutState(p.status).$2),
                onTap: () => _showPayout(p),
              ),
          ],
        ),
      ],
    );
  }
}

// ───────────── Retrait ─────────────

/// Demande de retrait vers le compte de versement (minimum fixé par le serveur, 1 000 FCFA).
class RetraitScreen extends StatefulWidget {
  const RetraitScreen({super.key});

  @override
  State<RetraitScreen> createState() => _RetraitScreenState();
}

class _RetraitScreenState extends State<RetraitScreen> {
  late final _amount = TextEditingController(text: '${context.store.driving.balance?.balance ?? ''}');
  bool _tried = false;

  /// Même clé tant que la demande ne change pas : un nouvel essai après une coupure ne crée pas deux retraits.
  String _key = ApiClient.newIdempotencyKey();
  int? _keyAmount;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final b = store.driving.balance;
    final min = b?.minPayoutAmount ?? 1000;
    final balance = b?.balance ?? 0;
    final amount = int.tryParse(_amount.text) ?? 0;
    final account = store.accountsOf(Role.transporteur).where((a) => a.isDefault).firstOrNull ?? store.accountsOf(Role.transporteur).firstOrNull;
    final error = amount < min ? 'Le minimum est de ${money(min)}.' : (amount > balance ? 'Ton solde est de ${money(balance)}.' : null);
    return Screen(
      top: const TopBar('Retirer mes gains'),
      foot: [
        AsyncCta(
          'Demander le retrait',
          enabled: account != null,
          validate: () {
            setState(() => _tried = true);
            return error == null;
          },
          action: () async {
            if (_keyAmount != amount) {
              _key = ApiClient.newIdempotencyKey();
              _keyAmount = amount;
            }
            await store.requestPayout(amount, _key);
            if (!context.mounted) return;
            toast(context, 'Retrait demandé : ${money(amount)} arrivent sur ton Mobile Money.');
            Navigator.maybePop(context);
          },
        ),
      ],
      children: [
        AppCard(tone: CardTone.yellow, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Solde retirable', style: Ts.small), Amount(formatNumber(balance))])),
        IfTextField(
          label: 'Montant à retirer',
          suffix: 'FCFA',
          controller: _amount,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(9)],
          hint: 'Minimum ${money(min)}',
          error: _tried ? error : null,
          onChanged: (_) => setState(() {}),
        ),
        if (account == null)
          AppCard(
            tone: CardTone.soft,
            onTap: () => context.go(R.comptes, args: Role.transporteur),
            child: const InfoRow(LucideIcons.circleAlert, 'Ajoute d’abord un compte de versement Mobile Money.'),
          )
        else
          Li(
            icon: LucideIcons.smartphone,
            title: mobileMoney[account.operator] ?? account.operator,
            subtitle: formatPhone(account.phone),
            trailing: TextLink('Changer', onTap: () => context.go(R.comptes, args: Role.transporteur)),
          ),
        const Lab('Le montant est réservé tout de suite, puis versé par l’équipe Finance ILT. Tu peux annuler tant que le retrait n’est pas traité.'),
      ],
    );
  }
}

// ───────────── Relevé ─────────────

class ReleveScreen extends StatefulWidget {
  const ReleveScreen({super.key});

  @override
  State<ReleveScreen> createState() => _ReleveScreenState();
}

class _ReleveScreenState extends State<ReleveScreen> {
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final store = context.store;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await store.loadLedger();
    } on ApiException catch (e) {
      _error = e.userMessage;
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final entries = context.store.driving.ledger;
    return Screen(
      top: const TopBar('Relevé'),
      gap: 0,
      children: [
        if (_loading && entries.isEmpty)
          const SkeletonList()
        else if (_error != null)
          EmptyCard(LucideIcons.wifiOff, 'Relevé indisponible', _error!)
        else if (entries.isEmpty)
          const EmptyCard(LucideIcons.receipt, 'Aucun mouvement', 'Tes gains et tes retraits apparaîtront ici.')
        else
          for (final e in entries)
            Li(
              icon: e.amount >= 0 ? LucideIcons.arrowDownLeft : LucideIcons.arrowUpRight,
              title: ledgerLabel(e.type),
              subtitle: [shortDate(e.createdAt), ?e.missionReference ?? e.payoutReference].join(' · '),
              trailing: AmountState('${e.amount >= 0 ? '+' : '−'} ${formatNumber(e.amount)}', 'Solde ${formatNumber(e.balanceAfter)}', tone: e.amount >= 0 ? Tone.success : Tone.neutral),
            ),
      ],
    );
  }
}
