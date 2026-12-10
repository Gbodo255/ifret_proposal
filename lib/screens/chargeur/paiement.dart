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

// Paiements du chargeur : un seul module pour l'acompte, le solde et le reste dû.
// Le chargeur choisit l'opérateur et le numéro à débiter ; le serveur ouvre le paiement et, avec
// FedaPay, envoie lui-même la demande sur ce téléphone. En secours (KKiaPay), il rend un widget
// que l'app ouvre. Seul le serveur dit si le paiement a réussi (`payment:status`, ou
// `GET /payments/:id` en secours).

/// Mention des frais quand leur montant n'est pas connu d'avance.
const kPaymentFees = 'Les frais de paiement s’ajoutent au montant affiché, à ta charge.';

/// Avant de payer : montant, frais de paiement estimés et total à valider sur le téléphone.
/// Le serveur rend le montant exact (`chargedAmount`) à l'ouverture du paiement.
class PaymentTotal extends StatelessWidget {
  const PaymentTotal({super.key, required this.amount, this.label = 'Montant'});
  final int amount;
  final String label;

  @override
  Widget build(BuildContext context) {
    final fee = context.store.paymentFee(amount);
    if (fee == 0) return const Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: InfoRow(LucideIcons.info, kPaymentFees));
    return AppCard(
      child: Column(
        spacing: 12,
        children: [
          Kv(label, formatNumber(amount), muted: false),
          Kv('Frais de paiement estimés', '+ ${formatNumber(fee)}', muted: false),
          const Hr(),
          Kv('Total à valider sur ton téléphone', money(amount + fee), total: true),
        ],
      ),
    );
  }
}

/// Paiement en cours : demande envoyée au téléphone (ou widget KKiaPay en secours), puis attente
/// de la confirmation du serveur.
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
    final p = _payment;
    // Montants du serveur dès qu'il a répondu ; avant, l'estimation montrée au formulaire.
    final fee = p?.customerFee ?? store.paymentFee(_r.amount);
    final total = p?.chargedAmount ?? _r.amount + fee;
    final phone = p == null || p.phone.isEmpty ? _r.phone : localPhone(p.phone);
    final operator = mobileMoney[p == null || p.operator.isEmpty ? _r.operator : p.operator.toLowerCase()] ?? _r.operator;
    final number = '+229 ${formatPhone(phone)} ($operator)';
    // Secours KKiaPay : le widget fait valider le débit ; ses frais s'ajoutent de son côté.
    final kkiapay = p?.widget != null;

    final (IconData icon, String title, String sub) = switch (status) {
      _ when _error != null => (LucideIcons.circleAlert, 'Le paiement n’a pas pu démarrer', _error!.userMessage),
      PaymentStatus.succeeded => (LucideIcons.circleCheck, 'Paiement confirmé', '${_r.label} de ${money(_r.amount)} reçu par i-fret.'),
      PaymentStatus.failed => (LucideIcons.circleX, 'Paiement refusé', '${_failureText(failure)} Aucun montant n’a été prélevé.'),
      PaymentStatus.expired => (LucideIcons.clock, 'Paiement expiré', 'Le délai de validation est passé. Tu peux réessayer.'),
      PaymentStatus.toReconcile => (LucideIcons.searchCheck, 'Vérification par ILT', 'Ton paiement doit être vérifié par l’équipe ILT. Tu es prévenu dès que c’est fait.'),
      _ when _closed => (LucideIcons.circlePause, 'Paiement non terminé', 'Tu as fermé la fenêtre de paiement sans valider. Rouvre-la pour payer ${money(total)}, ou choisis un autre moyen de paiement.'),
      _ when kkiapay => (LucideIcons.smartphone, 'Valide le paiement', 'Confirme le débit de ${money(total)} sur ton téléphone, au $number. On attend la confirmation du paiement.'),
      _ when p == null => (LucideIcons.smartphone, 'Valide le paiement', 'Envoi de la demande de paiement au $number…'),
      _ => (LucideIcons.smartphone, 'Valide le paiement', 'Une demande de paiement de ${money(total)} a été envoyée au $number. Valide-la avec ton code secret.'),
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
                Padding(padding: const EdgeInsets.only(top: 6), child: Amount(formatNumber(total), size: 38, unitSize: 16)),
                if (fee > 0)
                  Lab('${_r.label} ${money(total - fee)} + frais de paiement ${money(fee)}${p == null ? ' (estimés)' : ''}', align: TextAlign.center)
                else if (kkiapay || p == null)
                  const Lab(kPaymentFees, align: TextAlign.center),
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
              child: InfoRow(LucideIcons.lock, 'Tu valides le débit avec ton code secret Mobile Money. i-fret ne voit jamais ton code.'),
            ),
        ],
      ),
    );
  }
}

/// Ouvre le paiement : écran d'attente, qui rend vrai si un reste dû a été réglé.
Future<bool> startPay(BuildContext context, PayRequest request) async => await Navigator.pushNamed<Object?>(context, R.cPaiementEnCours, arguments: request) == true;

/// Formulaire du payeur d'un écran de paiement, prérempli avec le compte Mobile Money par défaut.
mixin PayerHolder<T extends StatefulWidget> on State<T> {
  PayerController? _payer;

  PayerController get payer {
    final store = context.store;
    return _payer ??= PayerController.fromAccount(store.accountOf(Role.chargeur), store.enabledOperators);
  }

  /// Opérateur et numéro à débiter, à placer dans l'écran.
  Widget payerForm() => PayerForm(controller: payer, operators: context.store.enabledOperators);

  @override
  void dispose() {
    _payer?.dispose();
    super.dispose();
  }
}

/// Paiement d'un montant déjà connu (acompte à relancer) : opérateur et numéro, puis paiement.
class PayerScreen extends StatefulWidget {
  const PayerScreen({super.key, required this.request});
  final PayRequest request;

  @override
  State<PayerScreen> createState() => _PayerScreenState();
}

class _PayerScreenState extends State<PayerScreen> with PayerHolder {
  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    return Screen(
      top: TopBar(r.purpose == PaymentPurpose.deposit ? 'Payer l’acompte' : 'Payer le solde'),
      gap: 16,
      foot: [
        Cta(
          'Payer ${money(r.amount)}',
          onTap: () {
            if (payer.validate()) startPay(context, r.withPayer(payer.operator, payer.phone));
          },
        ),
      ],
      children: [
        PaymentTotal(amount: r.amount, label: r.label),
        payerForm(),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: InfoRow(LucideIcons.lock, 'Tu valides le débit sur ton téléphone avec ton code secret Mobile Money. i-fret ne voit jamais ton code.'),
        ),
      ],
    );
  }
}

/// Blocage : un montant reste dû sur une course passée (409 OUTSTANDING_BALANCE). Il se règle
/// course par course, comme un solde.
class MontantDuScreen extends StatefulWidget {
  const MontantDuScreen({super.key});

  @override
  State<MontantDuScreen> createState() => _MontantDuScreenState();
}

class _MontantDuScreenState extends State<MontantDuScreen> with PayerHolder {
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
            if (!payer.validate()) return;
            final paid = await startPay(
              context,
              PayRequest(missionId: selected.$1, purpose: PaymentPurpose.balance, amount: selected.$3, operator: payer.operator, phone: payer.phone, label: 'Montant dû', outstanding: true),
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
        PaymentTotal(amount: selected.$3, label: 'Montant dû'),
        payerForm(),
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

class _SoldeCodeScreenState extends State<SoldeCodeScreen> with PayerHolder {
  String _code = '';
  bool _tried = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    // La course à payer est chargée par son identifiant si elle n'est pas connue.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final store = context.store;
      final ref = widget.courseRef;
      if (!mounted || store.courseExact(ref) != null) return;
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
    final course = store.courseExact(widget.courseRef);
    if (course == null) {
      return Screen(
        top: const TopBar('Code du transporteur'),
        foot: [if (_loadError != null) Cta('Retour', tone: CtaTone.outline, onTap: () => Navigator.maybePop(context))],
        children: [_loadError == null ? const SkeletonList(rows: 3) : EmptyCard(LucideIcons.circleAlert, 'Course introuvable', _loadError!)],
      );
    }
    final error = _code.trim().length < 4 ? 'Saisis le code affiché sur le téléphone du transporteur.' : null;
    return Screen(
      top: const TopBar('Code du transporteur'),
      gap: 16,
      foot: [
        Cta(
          'Payer ${money(course.balance)}',
          onTap: () {
            setState(() => _tried = true);
            if (!payer.validate() || error != null) return;
            startPay(
              context,
              PayRequest(missionId: course.id ?? course.ref, purpose: PaymentPurpose.balance, amount: course.balance, operator: payer.operator, phone: payer.phone, label: 'Solde', shortCode: _code.trim().toUpperCase()),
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
        PaymentTotal(amount: course.balance, label: 'Solde'),
        payerForm(),
      ],
    );
  }
}

/// Motif d'échec du serveur (`failureReason`) en français. Un code technique inconnu
/// (`SOME_CODE`) n'est pas montré tel quel ; un motif en clair l'est.
String _failureText(String? reason) => switch (reason) {
      'DECLINED' => 'Le débit a été refusé sur le téléphone ou par l’opérateur.',
      'PROVIDER_REFUSED' => 'Le service de paiement a refusé la demande. Vérifie le numéro et l’opérateur choisis.',
      'PROVIDER_UNAVAILABLE' => 'Le service de paiement ne répondait pas.',
      'MODE_UNAVAILABLE' => 'Ce moyen de paiement n’est pas disponible pour le moment.',
      'AMOUNT_MISMATCH' => 'Le montant payé ne correspond pas au montant attendu.',
      null || '' => 'Le débit n’a pas été validé.',
      final code when RegExp(r'^[A-Z0-9_]+$').hasMatch(code) => 'Le débit n’a pas été validé.',
      final text => 'Motif : $text.',
    };
