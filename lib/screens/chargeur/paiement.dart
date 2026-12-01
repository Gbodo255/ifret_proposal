import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/backend.dart' show ApiClient, ApiException, PaymentDto, PaymentPurpose, PaymentStatus;
import '../../data/store.dart';
import '../../routes.dart';
import '../../services/kkiapay.dart';
import '../../theme/tokens.dart';
import '../../widgets/extras.dart';
import '../../widgets/forms.dart';
import '../../widgets/layout.dart';
import '../../widgets/ui.dart';
import 'home.dart';

// Paiements du chargeur en mode serveur : un seul module pour l'acompte, le solde et le reste dû.
// Le serveur ouvre le paiement, le widget KKiaPay le fait valider, puis seul le serveur dit s'il
// a réussi (`payment:status`, ou `GET /payments/:id` en secours).

/// Mention à montrer avant chaque paiement : les frais de KKiaPay ne sont pas compris.
const kKkiapayFees = 'Les frais KKiaPay s’ajoutent au montant affiché, à ta charge.';

/// Paiement en cours : widget KKiaPay, puis attente de la confirmation du serveur.
class PaiementEnCoursScreen extends StatefulWidget {
  const PaiementEnCoursScreen({super.key, required this.request});
  final PayRequest request;

  /// Intervalle de relecture du paiement quand le temps réel se tait.
  static Duration pollEvery = const Duration(seconds: 4);

  @override
  State<PaiementEnCoursScreen> createState() => _PaiementEnCoursScreenState();
}

class _PaiementEnCoursScreenState extends State<PaiementEnCoursScreen> {
  /// Même clé pour rejouer la même tentative (coupure réseau) ; nouvelle clé pour réessayer après un échec.
  String _key = ApiClient.newIdempotencyKey();
  PaymentDto? _payment;
  ApiException? _error;
  bool _starting = false;
  Timer? _poll;

  /// Widget KKiaPay fermé sans payer : le paiement reste ouvert côté serveur.
  bool _closed = false;

  PayRequest get _r => widget.request;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _start({bool fresh = false}) async {
    if (fresh) _key = ApiClient.newIdempotencyKey();
    final store = context.store;
    setState(() {
      _starting = true;
      _error = null;
      _closed = false;
    });
    try {
      // Un paiement déjà en cours ou déjà confirmé (409) est rendu tel quel : on le suit.
      final p = await store.startPayment(_r, _key);
      if (!mounted) return;
      setState(() => _payment = p);
      if (p.widget != null) await _openWidget(p);
      _watch(p.id);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  /// Ouvre le widget KKiaPay ; fermé sans payer, l'écran propose de le rouvrir ou de changer de moyen.
  Future<void> _openWidget(PaymentDto p) async {
    final store = context.store;
    final tx = await openKkiapay(context, p.widget!, reason: '${_r.label} i-fret');
    if (!mounted) return;
    setState(() => _closed = tx == null);
    try {
      await store.checkPayment(p.id, transactionId: tx);
    } on ApiException {
      // KKiaPay indisponible : le serveur saura par le webhook, on relit le paiement plus tard.
    }
  }

  /// Rouvre le même paiement tant que le serveur rend son widget (pas encore envoyé à KKiaPay) ;
  /// sinon il avance déjà, ou il est fini, et l'écran le montre.
  Future<void> _reopen() async {
    final id = _payment?.id;
    if (id == null) return _start(fresh: true);
    final store = context.store;
    setState(() => _starting = true);
    try {
      final p = await store.refreshPayment(id);
      if (!mounted) return;
      setState(() {
        _payment = p;
        _closed = false;
      });
      if (p.widget != null) await _openWidget(p);
      _watch(p.id);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.userMessage);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  /// Secours du temps réel : relit le paiement jusqu'à un résultat définitif.
  void _watch(String id) {
    _poll?.cancel();
    _poll = Timer.periodic(PaiementEnCoursScreen.pollEvery, (timer) async {
      if (!mounted) return timer.cancel();
      final status = context.store.shipping.paymentStatus[id];
      if (status != null && (status.isFinal || status == PaymentStatus.toReconcile)) return timer.cancel();
      try {
        await context.store.refreshPayment(id);
      } on ApiException {
        // Réseau absent : on réessaie au prochain tour.
      }
    });
  }

  /// Paiement confirmé : on passe à la suite selon ce qui a été payé.
  void _continue() {
    final store = context.store;
    if (_r.outstanding) return Navigator.pop(context, true);
    if (_r.purpose == PaymentPurpose.deposit) {
      store.resetDraft();
      Navigator.pushNamedAndRemoveUntil(context, R.cRecherche, ModalRoute.withName(R.c), arguments: _r.missionId);
    } else {
      Navigator.pushNamedAndRemoveUntil(context, R.cSuivi, ModalRoute.withName(R.c), arguments: _r.missionId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final store = context.store;
    final id = _payment?.id;
    final status = id == null ? null : store.shipping.paymentStatus[id];
    final failure = id == null ? null : store.shipping.paymentFailure[id];
    final operator = mobileMoney[_r.operator] ?? _r.operator;

    final (IconData icon, String title, String sub) = switch (status) {
      _ when _error != null => (LucideIcons.circleAlert, 'Le paiement n’a pas pu démarrer', _error!.userMessage),
      PaymentStatus.succeeded => (LucideIcons.circleCheck, 'Paiement confirmé', '${_r.label} de ${money(_r.amount)} reçu par i-fret.'),
      PaymentStatus.failed => (LucideIcons.circleX, 'Paiement refusé', failure == null ? 'Le débit n’a pas été validé. Aucun montant n’a été prélevé.' : 'Motif : $failure. Aucun montant n’a été prélevé.'),
      PaymentStatus.expired => (LucideIcons.clock, 'Paiement expiré', 'Le délai de validation est passé. Tu peux réessayer.'),
      PaymentStatus.toReconcile => (LucideIcons.searchCheck, 'Vérification par ILT', 'Ton paiement doit être vérifié par l’équipe ILT. Tu es prévenu dès que c’est fait.'),
      _ when _closed => (LucideIcons.circlePause, 'Paiement non terminé', 'Tu as fermé la fenêtre de paiement sans valider. Rouvre-la pour payer ${money(_r.amount)}, ou choisis un autre moyen de paiement.'),
      _ => (LucideIcons.smartphone, 'Valide le paiement', 'Confirme le débit de ${money(_r.amount)} sur ton téléphone ($operator, +229 ${formatPhone(_r.phone)}). On attend la confirmation de KKiaPay.'),
    };
    final open = _error == null && (status == null || !status.isFinal) && status != PaymentStatus.toReconcile;
    final waiting = open && !_closed;
    final closed = open && _closed;
    final failed = _error != null || status == PaymentStatus.failed || status == PaymentStatus.expired;

    return PopScope(
      // Pendant l'attente, le paiement continue côté serveur : revenir ne l'annule pas.
      canPop: !_starting,
      child: Screen(
        top: TopBar(_r.label, close: true),
        gap: 16,
        foot: [
          if (status == PaymentStatus.succeeded)
            Cta('Continuer', onTap: _continue)
          else if (failed) ...[
            Cta('Réessayer', icon: LucideIcons.rotateCw, busy: _starting, onTap: () => _start(fresh: _error == null || !_error!.isNetwork)),
            LinkBtn('Changer de moyen de paiement', onTap: () => Navigator.maybePop(context)),
          ] else if (closed) ...[
            Cta('Rouvrir le paiement', icon: LucideIcons.rotateCw, busy: _starting, onTap: _reopen),
            // Nouvelle tentative (nouvelle clé) : le serveur remplace le paiement resté ouvert.
            LinkBtn('Changer de moyen de paiement', onTap: () => Navigator.maybePop(context)),
          ] else if (status == PaymentStatus.toReconcile)
            Cta('Retour à l’accueil', tone: CtaTone.outline, onTap: () => context.home(Role.chargeur))
          else
            LinkBtn('Revenir plus tard', onTap: () => context.home(Role.chargeur)),
        ],
        children: [
          AppCard(
            tone: CardTone.soft,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
            child: Column(
              spacing: 6,
              children: [
                Tag(_r.label),
                Padding(padding: const EdgeInsets.only(top: 6), child: Amount(formatNumber(_r.amount), size: 38, unitSize: 16)),
                const Lab(kKkiapayFees, align: TextAlign.center),
              ],
            ),
          ),
          Column(
            spacing: 10,
            children: [
              if (waiting)
                SizedBox(width: 44, height: 44, child: CircularProgressIndicator(strokeWidth: 3, color: c.ink))
              else
                Icon(icon, size: 44, color: failed ? c.danger : c.ink),
              Semantics(header: true, liveRegion: true, child: Text(title, textAlign: TextAlign.center, style: Ts.h1)),
              Sub(sub, align: TextAlign.center),
            ],
          ),
          if (waiting)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: InfoRow(LucideIcons.lock, 'Tu valides le débit avec ton code PIN Mobile Money. i-fret ne voit jamais ton code.'),
            ),
        ],
      ),
    );
  }
}

/// Ouvre le paiement : écran d'attente, qui rend vrai si un reste dû a été réglé.
Future<bool> startPay(BuildContext context, PayRequest request) async => await Navigator.pushNamed<Object?>(context, R.cPaiementEnCours, arguments: request) == true;

/// Blocage : un montant reste dû sur une course passée (409 OUTSTANDING_BALANCE). Il se règle
/// course par course, comme un solde.
class MontantDuScreen extends StatefulWidget {
  const MontantDuScreen({super.key});

  @override
  State<MontantDuScreen> createState() => _MontantDuScreenState();
}

class _MontantDuScreenState extends State<MontantDuScreen> {
  String? _operator;
  String? _selected;

  /// Courses dues : celles du refus du serveur, complétées par la liste des courses.
  List<(String id, String reference, int amount)> _owed(AppStore store) {
    final items = <String, (String, String, int)>{
      for (final o in store.shipping.owed) o.id: (o.id, o.reference, o.outstandingAmount),
    };
    for (final c in store.owedCourses) {
      items[c.id ?? c.ref] = (c.id ?? c.ref, c.ref, c.outstandingAmount);
    }
    return items.values.where((o) => o.$3 > 0).toList();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final owed = _owed(store);
    final account = store.accountOf(Role.chargeur);
    final operator = _operator ?? account.operator;
    final selected = owed.where((o) => o.$1 == _selected).firstOrNull ?? owed.firstOrNull;
    final total = owed.fold(0, (sum, o) => sum + o.$3);

    if (owed.isEmpty) {
      return Screen(
        top: const TopBar('Montant dû'),
        foot: [Cta('Nouvelle demande', onTap: () => startRequest(context))],
        children: const [
          Heading('Tout est réglé', sub: 'Plus rien n’est dû sur tes courses passées : tu peux commander à nouveau.'),
        ],
      );
    }
    return Screen(
      top: const TopBar('Montant dû'),
      gap: 16,
      foot: [
        Cta(
          'Payer ${money(selected!.$3)}',
          onTap: () async {
            final paid = await startPay(
              context,
              PayRequest(missionId: selected.$1, purpose: PaymentPurpose.balance, amount: selected.$3, operator: operator, phone: account.phone, label: 'Montant dû', outstanding: true),
            );
            if (paid && context.mounted) {
              try {
                await store.refresh();
              } on ApiException catch (e) {
                if (context.mounted) toast(context, e.userMessage);
              }
            }
          },
        ),
      ],
      children: [
        Heading('Un montant reste dû', sub: 'Après une réclamation, une part du prix de ${owed.length > 1 ? 'tes courses' : 'ta course'} n’a pas été réglée. Règle-la pour commander à nouveau.'),
        AppCard(
          tone: CardTone.yellow,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [const Text('Total dû', style: Ts.small), Amount(formatNumber(total), size: 34, unitSize: 15)],
          ),
        ),
        Column(
          spacing: 8,
          children: [
            for (final o in owed)
              Opt(
                selected: o == selected,
                onTap: () => setState(() => _selected = o.$1),
                child: Row(
                  spacing: 12,
                  children: [
                    const Icon(LucideIcons.package),
                    Expanded(child: Text(o.$2, style: Ts.b)),
                    Text(money(o.$3), style: Ts.b),
                    Rad(o == selected),
                  ],
                ),
              ),
          ],
        ),
        PaymentMethodPicker(value: operator, onChanged: (m) => setState(() => _operator = m), phone: account.phone),
        const Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: InfoRow(LucideIcons.info, kKkiapayFees)),
      ],
    );
  }
}

/// Solde sur place : le chargeur saisit le code court affiché par le transporteur.
class SoldeCodeScreen extends StatefulWidget {
  const SoldeCodeScreen({super.key, this.courseRef});
  final String? courseRef;

  @override
  State<SoldeCodeScreen> createState() => _SoldeCodeScreenState();
}

class _SoldeCodeScreenState extends State<SoldeCodeScreen> {
  String _code = '';
  bool _tried = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    // Mode serveur : la course à payer est chargée par son identifiant si elle n'est pas connue.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final store = context.store;
      final ref = widget.courseRef;
      if (!mounted || !store.live || store.courseExact(ref) != null) return;
      if (ref == null) return setState(() => _loadError = 'Aucune course à payer.');
      try {
        await store.loadCourse(ref);
      } on ApiException catch (e) {
        if (mounted) setState(() => _loadError = e.userMessage);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    // Jamais le repli de course() pour un paiement : la course exacte, ou rien.
    final course = store.live ? store.courseExact(widget.courseRef) : store.course(widget.courseRef);
    if (course == null) {
      return Screen(
        top: const TopBar('Code du transporteur'),
        foot: [if (_loadError != null) Cta('Retour', tone: CtaTone.outline, onTap: () => Navigator.maybePop(context))],
        children: [_loadError == null ? const SkeletonList(rows: 3) : EmptyCard(LucideIcons.circleAlert, 'Course introuvable', _loadError!)],
      );
    }
    final account = store.accountOf(Role.chargeur);
    final error = _code.trim().length < 4 ? 'Saisis le code affiché sur le téléphone du transporteur.' : null;
    return Screen(
      top: const TopBar('Code du transporteur'),
      gap: 16,
      foot: [
        Cta(
          'Payer ${money(course.balance)}',
          onTap: () {
            setState(() => _tried = true);
            if (error != null) return;
            startPay(
              context,
              PayRequest(missionId: course.id ?? course.ref, purpose: PaymentPurpose.balance, amount: course.balance, operator: account.operator, phone: account.phone, label: 'Solde', shortCode: _code.trim().toUpperCase()),
            );
          },
        ),
      ],
      children: [
        const Heading('Payer avec le code', sub: 'Le transporteur affiche un code de paiement sur son téléphone. Saisis-le pour régler le solde sur place.'),
        IfTextField(
          label: 'Code de paiement',
          placeholder: 'K7M2QX',
          icon: LucideIcons.keyRound,
          error: _tried ? error : null,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')), LengthLimitingTextInputFormatter(12)],
          onChanged: (v) => setState(() => _code = v),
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
    );
  }
}
