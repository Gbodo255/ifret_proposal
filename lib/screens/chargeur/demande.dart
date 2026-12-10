import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/backend.dart' show ApiException, GoodsCategoryDto, LatLng, MissionStatus, PaymentPurpose, VehicleCategoryDto;
import '../../data/store.dart';
import '../../routes.dart';
import '../../services/polyline.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand.dart';
import '../../widgets/extras.dart';
import '../../widgets/forms.dart';
import '../../widgets/layout.dart';
import '../../widgets/map.dart';
import '../../widgets/ui.dart';
import 'course_live.dart';
import 'paiement.dart';

// Parcours « créer une demande et payer l'acompte » : cinq étapes, puis paiement et recherche.
// La demande en cours de saisie vit dans le magasin : chaque étape la complète.

/// Message d'erreur rouge sous un groupe de champs.
class _Error extends StatelessWidget {
  const _Error(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Row(
          spacing: 8,
          children: [
            Icon(LucideIcons.circleAlert, size: 16, color: context.c.danger),
            Expanded(child: Text(text, style: Ts.small.copyWith(fontWeight: FontWeight.w600, color: context.c.danger))),
          ],
        ),
      );
}

String _goodsName(GoodsCategoryDto category) =>
    goodsCodes.entries.where((entry) => entry.value == category.code).firstOrNull?.key ?? category.code.replaceAll('_', ' ');

String _vehicleName(VehicleCategoryDto category) => Vehicle.ofCode(category.code)?.name ?? category.code.replaceAll('_', ' ');

Widget _vehicleImage(VehicleCategoryDto category, {double width = 96, double height = 72}) {
  final vehicle = Vehicle.ofCode(category.code);
  return vehicle == null
      ? SizedBox(width: width, height: height, child: const Icon(LucideIcons.truck))
      : VehicleImg(vehicle, width: width, height: height, imageWidth: width);
}

class _CatalogGate extends StatefulWidget {
  const _CatalogGate({required this.builder});
  final WidgetBuilder builder;

  @override
  State<_CatalogGate> createState() => _CatalogGateState();
}

class _CatalogGateState extends State<_CatalogGate> {
  Future<void>? _loading;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loading ??= context.store.loadOrderCatalog();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
        future: _loading,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Screen(top: TopBar('Nouvelle demande'), children: [SkeletonList()]);
          }
          if (snapshot.hasError) {
            final error = snapshot.error;
            final message = error is ApiException ? error.userMessage : 'Le catalogue ne peut pas être chargé. Réessaie.';
            return Screen(
              top: const TopBar('Nouvelle demande'),
              foot: [Cta('Réessayer', onTap: () => setState(() => _loading = context.store.loadOrderCatalog()))],
              children: [_Error(message)],
            );
          }
          return widget.builder(context);
        },
      );
}

/// Étape 1 : trajet, sur la carte.
class TrajetScreen extends StatefulWidget {
  const TrajetScreen({super.key});

  @override
  State<TrajetScreen> createState() => _TrajetScreenState();
}

class _TrajetScreenState extends State<TrajetScreen> {
  bool _tried = false;
  bool _started = false;
  bool _loading = false;
  int _request = 0;
  String? _routeError;
  List<Place> _route = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _calculateRoute();
    });
  }

  Future<void> _calculateRoute() async {
    final store = context.store;
    final draft = store.draft;
    final pickup = draft.pickup, dropoff = draft.dropoff;
    final request = ++_request;
    store.update(() => draft.route = null);
    setState(() {
      _route = const [];
      _routeError = null;
      _loading = pickup != null && dropoff != null;
    });
    if (pickup == null || dropoff == null) return;
    try {
      final result = await store.api.drivingRoute(LatLng(pickup.lat, pickup.lng), LatLng(dropoff.lat, dropoff.lng));
      final points = decodePolyline(result.polyline);
      if (points.length < 2 || points.any((p) => !p.lat.isFinite || !p.lng.isFinite || p.lat.abs() > 90 || p.lng.abs() > 180)) {
        throw const ApiException(502, 'ROUTE_INVALID', 'Invalid route polyline.');
      }
      if (!mounted || request != _request || store.draft != draft || draft.pickup != pickup || draft.dropoff != dropoff) return;
      store.update(() => draft.route = result);
      setState(() {
        _route = points;
        _loading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || request != _request || store.draft != draft || draft.pickup != pickup || draft.dropoff != dropoff) return;
      setState(() {
        _loading = false;
        _routeError = switch (error.code) {
          'PROVIDER_UNAVAILABLE' || 'ROUTE_INVALID' => 'L’itinéraire routier est indisponible. Réessaie.',
          _ => error.userMessage,
        };
      });
    }
  }

  void _changePlace(AppStore store, Place picked, {required bool dropoff}) {
    store.update(() {
      final draft = store.draft;
      if (dropoff) {
        draft.dropoff = picked;
      } else {
        draft.pickup = picked;
      }
      draft
        ..route = null
        ..invalidateQuote();
    });
    _calculateRoute();
  }

  String? _error(Draft d) {
    final (pickup, dropoff) = (d.pickup, d.dropoff);
    if (pickup == null) return 'Choisis le lieu de chargement.';
    if (dropoff == null) return 'Choisis le lieu de livraison.';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final draft = store.draft;
    final error = _tried ? _error(draft) : null;

    Future<void> choose({required bool dropoff}) async {
      final picked = await pickPlace(context, title: dropoff ? 'Lieu de livraison' : 'Lieu de chargement', initial: dropoff ? draft.dropoff : draft.pickup);
      if (picked != null && context.mounted) _changePlace(store, picked, dropoff: dropoff);
    }

    Widget place(String label, Place? p, {required bool dropoff}) => FieldBox(
          height: 56,
          muted: p == null,
          onTap: () => choose(dropoff: dropoff),
          children: [
            RouteDot(dropoff: dropoff),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Lab(label),
                  Text(p?.name ?? 'Choisir sur la carte', maxLines: 1, overflow: TextOverflow.ellipsis, style: p == null ? null : Ts.b),
                ],
              ),
            ),
            Icon(p == null ? LucideIcons.mapPinned : LucideIcons.pencil, size: 18),
          ],
        );

    return MapSheetScreen(
      mapFraction: .46,
      pickup: draft.pickup,
      dropoff: draft.dropoff,
      route: _route,
      showFallbackLine: false,
      overlay: [IconBtn(LucideIcons.x, label: 'Fermer', tone: IbTone.floating, onTap: () => Navigator.maybePop(context))],
      foot: [
        Cta(
          'Continuer',
          onTap: _loading || (_error(draft) == null && draft.route == null) ? null : () {
            setState(() => _tried = true);
            if (_error(draft) == null) context.go(R.cMarchandise);
          },
        ),
      ],
      children: [
        const StepHeader(1, 5, 'Trajet', padding: EdgeInsets.zero),
        Semantics(header: true, child: const Text('D’où à où ?', style: Ts.h1)),
        Column(
          spacing: 8,
          children: [
            place('Chargement', draft.pickup, dropoff: false),
            place('Livraison', draft.dropoff, dropoff: true),
          ],
        ),
        if (error != null) _Error(error),
        if (store.addresses.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in store.addresses.take(4))
                Tag(
                  a.label,
                  tone: Tone.outline,
                  icon: LucideIcons.mapPin,
                  height: 32,
                  // Une adresse enregistrée connaît déjà son usage : chargement ou livraison.
                  onTap: () => _changePlace(store, Place(a.label, a.place.detail, a.place.lat, a.place.lng), dropoff: a.kind == AddressKind.dropoff),
                ),
            ],
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: 12,
          children: [
            const Sub('Distance estimée'),
            Flexible(child: Text(_loading ? 'Calcul en cours…' : draft.route == null ? '—' : '${draft.routeDistance} · ${draft.routeDuration}', style: Ts.b)),
          ],
        ),
        if (_routeError != null) ...[
          _Error(_routeError!),
          LinkBtn('Réessayer le calcul', onTap: _calculateRoute),
        ],
      ],
    );
  }
}

/// Étape 2 : nature, poids (obligatoire), volume (facultatif), nombre de colis.
class MarchandiseScreen extends StatefulWidget {
  const MarchandiseScreen({super.key});

  @override
  State<MarchandiseScreen> createState() => _MarchandiseScreenState();
}

class _MarchandiseScreenState extends State<MarchandiseScreen> {
  final _kg = TextEditingController();
  final _m3 = TextEditingController();
  bool _tried = false;
  bool _filled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_filled) return;
    _filled = true;
    final d = context.store.draft;
    _kg.text = d.kg > 0 ? '${d.kg}' : '';
    _m3.text = d.m3 > 0 ? formatM3(d.m3) : '';
  }

  @override
  void dispose() {
    _kg.dispose();
    _m3.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _CatalogGate(builder: _buildForm);

  Widget _buildForm(BuildContext context) {
    final store = context.store;
    final d = store.draft;
    void setKg(num v) => store.update(() {
      d.kg = v.toInt();
      d.invalidateQuote();
    });
    void setM3(num v) => store.update(() {
      d.m3 = v.toDouble();
      d.invalidateQuote();
    });
    final invalid = d.kg <= 0 || d.kg > 100000;
    final error = !_tried || !invalid ? null : d.kg <= 0 ? 'Indique le poids de ta marchandise.' : 'Le poids dépasse la limite autorisée.';
    final category = store.goodsCategories.where((g) => g.id == d.goodsCategoryId && g.allowed).firstOrNull;

    return Screen(
      top: const TopBar('Nouvelle demande'),
      steps: const StepHeader(2, 5, 'Marchandise'),
      padding: const EdgeInsets.all(16),
      gap: 16,
      foot: [
        Cta(
          'Continuer',
          onTap: () {
            setState(() => _tried = true);
            if (invalid || category == null) return;
            context.go(R.cVehicule);
          },
        ),
      ],
      children: [
        Semantics(header: true, child: const Text('Qu’est-ce qu’on transporte ?', style: Ts.h1)),
        if (store.goodsCategories.isEmpty)
          const _Error('Aucune catégorie de marchandise n’est disponible.')
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final goods in store.goodsCategories)
                Pill(
                  goods.allowed ? _goodsName(goods) : '${_goodsName(goods)} · interdit',
                  selected: goods.id == d.goodsCategoryId,
                  onTap: goods.allowed ? () => store.update(() {
                    d.goodsCategoryId = goods.id;
                    d.category = _goodsName(goods);
                    d.invalidateQuote();
                  }) : null,
                ),
            ],
          ),
        if (_tried && category == null) const _Error('Choisis une catégorie de marchandise autorisée.'),
        _MeasureCard(
          title: 'Poids estimé',
          fieldKey: const ValueKey('cargo-weight'),
          controller: _kg,
          unit: 'kg',
          value: d.kg,
          step: 500,
          presets: const [1000, 5000, 8000, 10000, 20000],
          presetLabel: (p) => '${p ~/ 1000} t',
          error: error,
          onChanged: setKg,
        ),
        _MeasureCard(
          title: 'Volume estimé',
          optional: true,
          fieldKey: const ValueKey('cargo-volume'),
          controller: _m3,
          unit: 'm³',
          value: d.m3,
          step: 5,
          decimal: true,
          presets: const [5, 20, 40, 60, 90],
          presetLabel: (p) => '$p m³',
          onChanged: setM3,
        ),
        const InfoRow(LucideIcons.info, 'Tape le chiffre exact ou choisis un raccourci. Le transporteur vérifie au chargement.', iconSize: 14),
        QuantityStepper(label: 'Nombre de colis', fieldKey: const ValueKey('cargo-parcels'), value: d.parcels, max: 10000, onChanged: (v) => store.update(() {
          d.parcels = v;
          d.invalidateQuote();
        })),
        IfCheckbox(
          label: 'Marchandise fragile',
          description: 'Le transporteur est prévenu de manipuler avec soin.',
          value: d.fragile,
          onChanged: (v) => store.update(() {
            d.fragile = v;
            d.invalidateQuote();
          }),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Row(
              spacing: 12,
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [Text('Photos de la marchandise', style: Ts.b), Lab('Utiles au transporteur et en cas de litige')],
                  ),
                ),
                Tag('${d.photos.length} sur 4', tone: Tone.neutral),
              ],
            ),
            PhotoStrip(d.photos, max: 4, onChanged: () => store.update(d.invalidateQuote)),
          ],
        ),
      ],
    );
  }
}

/// Bloc de saisie d'une quantité : le chiffre se tape directement, ou boutons − / + et raccourcis.
/// [optional] : peut rester vide (0), le bouton − peut alors y revenir.
class _MeasureCard extends StatelessWidget {
  const _MeasureCard({
    required this.title,
    required this.controller,
    required this.unit,
    required this.value,
    required this.step,
    required this.presets,
    required this.presetLabel,
    required this.onChanged,
    this.optional = false,
    this.decimal = false,
    this.error,
    this.fieldKey,
  });

  final String title;
  final TextEditingController controller;
  final String unit;
  final num value;
  final int step;
  final List<int> presets;
  final String Function(int) presetLabel;
  final ValueChanged<num> onChanged;
  final bool optional;
  final bool decimal;
  final String? error;
  final Key? fieldKey;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    // Boutons et raccourcis : le champ reprend la nouvelle valeur.
    void pick(num v) {
      controller.text = v <= 0 ? '' : (decimal ? formatM3(v.toDouble()) : '$v');
      onChanged(v);
    }

    final lowest = optional ? 0 : step;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          Row(
            spacing: 8,
            children: [
              Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              if (optional) Lab('facultatif'),
            ],
          ),
          Row(
            spacing: 12,
            children: [
              IconBtn(LucideIcons.minus, label: 'Diminuer', size: 44, onTap: () => pick(value - step < lowest ? lowest : value - step)),
              Expanded(
                child: Container(
                  height: 60,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(kRadius),
                    border: Border.all(color: error != null ? c.danger : c.lineStrong, width: 1.5),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    spacing: 6,
                    children: [
                      Expanded(
                        child: Semantics(
                          label: title,
                          child: TextField(
                            key: fieldKey,
                            controller: controller,
                            textAlign: TextAlign.center,
                            keyboardType: TextInputType.numberWithOptions(decimal: decimal),
                            inputFormatters: decimal
                                ? [TextInputFormatter.withFunction((oldValue, newValue) =>
                                    RegExp(r'^\d{0,4}([.,]\d{0,2})?$').hasMatch(newValue.text) ? newValue : oldValue)]
                                : [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                            onChanged: (v) => onChanged(decimal ? double.tryParse(v.replaceAll(',', '.')) ?? 0 : int.tryParse(v) ?? 0),
                            style: Ts.num(30).copyWith(color: c.ink),
                            decoration: InputDecoration.collapsed(hintText: optional ? '—' : '0', hintStyle: Ts.num(30).copyWith(color: c.lineStrong)),
                          ),
                        ),
                      ),
                      Text(unit, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.muted)),
                    ],
                  ),
                ),
              ),
              IconBtn(LucideIcons.plus, label: 'Augmenter', tone: IbTone.primary, size: 44, onTap: () => pick(value + step)),
            ],
          ),
          if (error != null) _Error(error!),
          Row(
            spacing: 6,
            children: [
              for (final p in presets)
                Expanded(child: Pill(presetLabel(p), height: 32, expand: true, selected: p == value, onTap: () => pick(p))),
            ],
          ),
        ],
      ),
    );
  }
}

/// Étape 3 : type de véhicule.
class VehiculeScreen extends StatelessWidget {
  const VehiculeScreen({super.key});

  @override
  Widget build(BuildContext context) => _CatalogGate(builder: _buildForm);

  Widget _buildForm(BuildContext context) {
    final store = context.store;
    final d = store.draft;
    final selected = store.vehicleCategories.where((v) => v.id == d.vehicleCategoryId).firstOrNull;
    final tooLarge = selected != null &&
        (d.kg > selected.maxPayloadKg || (selected.maxVolumeM3 != null && d.m3 > selected.maxVolumeM3!));
    return Screen(
      top: const TopBar('Nouvelle demande'),
      steps: const StepHeader(3, 5, 'Véhicule'),
      padding: const EdgeInsets.all(16),
      gap: 12,
      foot: [Cta('Continuer', onTap: selected == null || tooLarge ? null : () => context.go(R.cDetails))],
      children: [
        Heading(
          'Quel véhicule ?',
          sub: 'Choisis un véhicule adapté à ta marchandise.',
        ),
        if (store.vehicleCategories.isEmpty) const _Error('Aucun véhicule n’est disponible.'),
        for (final v in store.vehicleCategories)
          Opt(
            selected: v.id == d.vehicleCategoryId,
            onTap: () => store.update(() {
              d.vehicleCategoryId = v.id;
              d.invalidateQuote();
            }),
            child: Row(
              spacing: 12,
              children: [
                _vehicleImage(v, width: 88),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(_vehicleName(v), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                      Lab('Jusqu’à ${formatNumber(v.maxPayloadKg)} kg${v.maxVolumeM3 == null ? '' : ' · ${v.maxVolumeM3!.toStringAsFixed(v.maxVolumeM3! % 1 == 0 ? 0 : 1)} m³'}'),
                    ],
                  ),
                ),
                Rad(v.id == d.vehicleCategoryId),
              ],
            ),
          ),
        if (tooLarge) _Error('${_vehicleName(selected)} : trop petit pour ${d.load}. Choisis un véhicule plus grand.'),
      ],
    );
  }
}

/// Étape 4 : date du transport et destinataire.
class DetailsScreen extends StatefulWidget {
  const DetailsScreen({super.key});

  @override
  State<DetailsScreen> createState() => _DetailsScreenState();
}

class _DetailsScreenState extends State<DetailsScreen> {
  bool _tried = false;

  /// Date puis heure du départ. Fermer l'une des deux fenêtres ne change rien.
  Future<void> _schedule() async {
    final store = context.store;
    try {
      await store.loadOrderConfig();
    } on ApiException catch (error) {
      if (mounted) toast(context, error.userMessage);
      return;
    }
    if (!mounted) return;
    final now = DateTime.now();
    final maxDays = store.orderConfig?.maxScheduleDays;
    if (maxDays == null || maxDays <= 0) {
      toast(context, 'La programmation n’est pas disponible pour le moment.');
      return;
    }
    final last = now.add(Duration(days: maxDays));
    final previous = store.draft.scheduled;
    final current = previous != null && previous.isAfter(now) && previous.isBefore(last) ? previous : now;
    final day = await showDatePicker(context: context, initialDate: current, firstDate: now, lastDate: last, helpText: 'Jour du chargement');
    if (day == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(current), helpText: 'Heure du chargement');
    if (time == null || !mounted) return;
    final chosen = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    if (!chosen.isAfter(DateTime.now()) || chosen.isAfter(last)) {
      toast(context, 'Choisis une date future dans la période autorisée.');
      return;
    }
    store.update(() {
      store.draft.scheduled = chosen;
      store.draft.invalidateQuote();
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final d = store.draft;
    final l10n = MaterialLocalizations.of(context);
    final nameError = requiredError(d.recipientName, 'Indique le nom du destinataire.');
    final numberError = phoneError(d.recipientPhone);

    Widget when({required bool now, required IconData icon, required String label, required String sub, required VoidCallback onTap}) => Expanded(
          child: Opt(
            selected: (d.scheduled == null) == now,
            onTap: onTap,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Icon(icon, size: 22), Rad((d.scheduled == null) == now)]),
                const SizedBox(height: 18),
                Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                Lab(sub),
              ],
            ),
          ),
        );

    return Screen(
      top: const TopBar('Nouvelle demande'),
      steps: const StepHeader(4, 5, 'Date et destinataire'),
      padding: const EdgeInsets.all(16),
      foot: [
        AsyncCta(
          'Voir le prix',
          validate: () {
            setState(() => _tried = true);
            return nameError == null && numberError == null;
          },
          // Avec le serveur, c'est lui qui chiffre la demande.
          action: () async {
            await context.store.priceDraft();
            if (context.mounted) context.go(R.cRecap);
          },
        ),
      ],
      children: [
        Semantics(header: true, child: const Text('Quand, et pour qui ?', style: Ts.h1)),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              when(now: true, icon: LucideIcons.clock, label: 'Maintenant', sub: 'Dès qu’un transporteur accepte', onTap: () => store.update(() {
                d.scheduled = null;
                d.invalidateQuote();
              })),
              when(
                now: false,
                icon: LucideIcons.calendar,
                label: 'Programmer',
                sub: d.scheduled == null ? 'Choisir le jour et l’heure' : '${l10n.formatMediumDate(d.scheduled!)} · ${l10n.formatTimeOfDay(TimeOfDay.fromDateTime(d.scheduled!), alwaysUse24HourFormat: true)}',
                onTap: _schedule,
              ),
            ],
          ),
        ),
        Padding(padding: const EdgeInsets.only(top: 4), child: Semantics(header: true, child: const Text('Destinataire', style: Ts.h2))),
        IfTextField(
          label: 'Nom',
          initialValue: d.recipientName,
          icon: LucideIcons.user,
          autofillHints: const [AutofillHints.name],
          error: _tried ? nameError : null,
          onChanged: (v) => setState(() {
            d.recipientName = v;
            d.invalidateQuote();
          }),
        ),
        PhoneField(
          label: 'Numéro',
          initialValue: d.recipientPhone,
          hint: 'Il reçoit par SMS le lien de suivi et son code de livraison.',
          error: _tried ? numberError : null,
          onChanged: (v) => setState(() {
            d.recipientPhone = v;
            d.invalidateQuote();
          }),
        ),
        IfCheckbox(
          label: 'Besoin de manutention',
          description: 'Aide au chargement ou au déchargement.',
          value: d.handling,
          onChanged: (v) => store.update(() {
            d.handling = v;
            d.invalidateQuote();
          }),
        ),
      ],
    );
  }
}

/// Étape 5 : fourchette de prix, acompte et récapitulatif.
class RecapScreen extends StatefulWidget {
  const RecapScreen({super.key});

  @override
  State<RecapScreen> createState() => _RecapScreenState();
}

class _RecapScreenState extends State<RecapScreen> {
  bool _pricing = false;

  /// Code promo : la demande est rechiffrée avec lui ; refusé, le prix reste celui d'avant.
  Future<void> _promo(BuildContext context) async {
    final store = context.store;
    var code = store.draft.promoCode;
    final entered = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              const Text('Code promo', style: Ts.h2),
              IfTextField(
                label: 'Ton code',
                initialValue: code,
                placeholder: 'BIENVENUE',
                icon: LucideIcons.ticket,
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9_-]')), LengthLimitingTextInputFormatter(32)],
                onChanged: (v) => code = v.toUpperCase(),
              ),
              Cta('Appliquer', onTap: () => Navigator.pop(sheet, code.trim())),
              if (store.draft.promoCode.isNotEmpty) LinkBtn('Retirer le code', onTap: () => Navigator.pop(sheet, '')),
            ],
          ),
        ),
      ),
    );
    if (entered == null || !context.mounted) return;
    setState(() => _pricing = true);
    try {
      await store.priceDraft(promoCode: entered);
      if (context.mounted && entered.isNotEmpty) toast(context, 'Code $entered appliqué');
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.userMessage);
    } finally {
      if (mounted) setState(() => _pricing = false);
    }
  }

  /// Véhicule conseillé par le serveur : la demande est rechiffrée avec lui.
  Future<void> _useSuggested(BuildContext context, VehicleCategoryDto v) async {
    final store = context.store;
    final draft = store.draft;
    final previous = draft.vehicleCategoryId;
    setState(() => _pricing = true);
    store.update(() => draft.vehicleCategoryId = v.id);
    try {
      await store.priceDraft();
    } on ApiException catch (e) {
      if (e.code != 'DRAFT_CHANGED' && identical(store.draft, draft)) {
        store.update(() => draft.vehicleCategoryId = previous);
      }
      if (context.mounted) toast(context, e.userMessage);
    } finally {
      if (mounted) setState(() => _pricing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final d = store.draft;
    final quote = d.quote;
    final vehicle = store.vehicleCategories.where((v) => v.id == d.vehicleCategoryId).firstOrNull;
    if (quote == null || vehicle == null) {
      return Screen(
        top: const TopBar('Nouvelle demande'),
        children: const [_Error('Le devis n’est pas disponible. Reviens à l’étape précédente pour le calculer.')],
      );
    }
    final suggestedCode = d.quote?.suggestedCode;
    final suggested = store.vehicleCategories.where((v) => v.code == suggestedCode).firstOrNull;
    final l10n = MaterialLocalizations.of(context);
    final when = d.scheduled == null ? 'maintenant' : '${l10n.formatMediumDate(d.scheduled!)}, ${l10n.formatTimeOfDay(TimeOfDay.fromDateTime(d.scheduled!), alwaysUse24HourFormat: true)}';
    return Screen(
      top: const TopBar('Nouvelle demande'),
      steps: const StepHeader(5, 5, 'Prix'),
      padding: const EdgeInsets.all(16),
      gap: 12,
      foot: [
        if (quote.depositAmount > 0)
          Cta('Confirmer et payer l’acompte', onTap: _pricing ? null : () => context.go(R.cPaiement))
        else
          AsyncCta('Confirmer la demande', enabled: !_pricing, action: () async {
            final course = await store.orderDraft();
            if (!context.mounted) return;
            if (course.serverStatus == MissionStatus.pendingDeposit) {
              context.go(R.cPaiement);
            } else {
              store.resetDraft();
              Navigator.pushNamedAndRemoveUntil(context, R.cRecherche, ModalRoute.withName(R.c), arguments: course.id);
            }
          }),
      ],
      children: [
        AppCard(
          tone: CardTone.yellow,
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [const Flexible(child: Text('Prix estimé de ta course', style: Ts.small)), Tag(d.distance, tone: Tone.dark)],
              ),
              LayoutBuilder(
                builder: (context, box) {
                  final size = box.maxWidth < 300 ? 24.0 : 30.0;
                  // Les deux prix sont déjà en très grand : ils ne suivent pas l'agrandissement du texte, sinon la ligne déborde.
                  Widget price(String label, int value) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [Text(label, style: Ts.lab), Text(formatNumber(value), textScaler: TextScaler.noScaling, style: Ts.num(size).copyWith(height: 34 / 30))],
                      );
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: 10,
                    children: [
                      price('De', d.priceMin),
                      const Expanded(child: Padding(padding: EdgeInsets.only(bottom: 15), child: DashLine())),
                      price('À', d.priceMax),
                      const Padding(
                        padding: EdgeInsets.only(bottom: 5),
                        child: Text('FCFA', textScaler: TextScaler.noScaling, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      ),
                    ],
                  );
                },
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(kRadius)),
                child: Row(
                  spacing: 12,
                  children: [
                    const Ic(LucideIcons.handCoins, size: 36, iconSize: 18),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [Text('Acompte à payer', style: Ts.b), Lab('Le solde se paie à l’arrivée')],
                      ),
                    ),
                    Text(money(d.deposit), style: Ts.num(17)),
                  ],
                ),
              ),
              Row(
                spacing: 8,
                children: [
                  const Icon(LucideIcons.ticket, size: 16),
                  Expanded(
                    child: Text(
                      d.promoCode.isEmpty ? 'Un code promo ?' : 'Code ${d.promoCode}${d.discount > 0 ? ' · − ${money(d.discount)}' : ''}',
                      style: Ts.small.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextLink(d.promoCode.isEmpty ? 'Ajouter' : 'Modifier', onTap: _pricing ? null : () => _promo(context)),
                ],
              ),
              Kv('Total estimé', money(quote.totalAmount), muted: false),
              if (suggested != null && suggested.id != vehicle.id)
                Row(
                  spacing: 8,
                  children: [
                    const Icon(LucideIcons.truck, size: 16),
                    Expanded(child: Text('ILT conseille : ${_vehicleName(suggested).toLowerCase()}', style: Ts.small.copyWith(fontWeight: FontWeight.w600))),
                    TextLink('Choisir', onTap: _pricing ? null : () => _useSuggested(context, suggested)),
                  ],
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  const Padding(padding: EdgeInsets.only(top: 1), child: Icon(LucideIcons.info, size: 14)),
                  const Expanded(child: Text('Le prix final dépend des frais imprévus validés par ILT. Des frais de paiement peuvent s’ajouter.', style: Ts.lab)),
                ],
              ),
            ],
          ),
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              RoutePoints(fromLabel: 'Chargement · $when', from: d.pickup?.name ?? '—', toLabel: 'Livraison · ${d.distance}', to: d.dropoff?.name ?? '—'),
              const Hr(),
              Row(
                spacing: 12,
                children: [
                  _vehicleImage(vehicle, width: 84, height: 60),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_vehicleName(vehicle), style: Ts.b),
                        Lab(d.cargo + (d.fragile ? ' · fragile' : '')),
                        Lab('Pour ${d.recipientName} · ${d.handling ? 'avec' : 'sans'} manutention'),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Lab('Annulation gratuite tant qu’aucun transporteur n’a accepté. Ensuite, une partie de l’acompte est retenue selon le barème.'),
        ),
      ],
    );
  }
}

/// Paiement de l'acompte par Mobile Money.
class PaiementScreen extends StatefulWidget {
  const PaiementScreen({super.key});

  @override
  State<PaiementScreen> createState() => _PaiementScreenState();
}

class _PaiementScreenState extends State<PaiementScreen> with PayerHolder {
  @override
  Widget build(BuildContext context) {
    final store = context.store;
    if (store.draft.quote == null || store.orderConfig == null) {
      return const Screen(
        top: TopBar('Payer l’acompte'),
        children: [_Error('Le devis ou les réglages de paiement ne sont pas disponibles. Reviens à l’étape précédente.')],
      );
    }
    if (store.enabledOperators.isEmpty) {
      return const Screen(
        top: TopBar('Payer l’acompte'),
        children: [_Error('Aucun moyen de paiement n’est disponible pour le moment.')],
      );
    }
    final deposit = store.draft.deposit;
    return Screen(
      top: const TopBar('Payer l’acompte'),
      gap: 16,
      foot: [
        AsyncCta(
          'Payer ${money(deposit)}',
          validate: payer.validate,
          action: () async {
            final Course course;
            try {
              course = await store.orderDraft();
            } on ApiException catch (e) {
              // Un montant reste dû sur une course passée : il faut le régler avant de commander.
              if (e.code == 'OUTSTANDING_BALANCE' && context.mounted) return context.go(R.cMontantDu);
              rethrow;
            }
            if (!context.mounted) return;
            if (course.serverStatus == MissionStatus.pendingDeposit) {
              await startPay(context, PayRequest(missionId: course.id!, purpose: PaymentPurpose.deposit, amount: course.deposit, operator: payer.operator, phone: payer.phone, label: 'Acompte'));
            } else {
              store.resetDraft();
              Navigator.pushNamedAndRemoveUntil(context, R.cRecherche, ModalRoute.withName(R.c), arguments: course.id);
            }
          },
        ),
      ],
      children: [
        AppCard(
          tone: CardTone.soft,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
          child: Column(
            spacing: 4,
            children: [
              const Tag('Acompte'),
              Padding(padding: const EdgeInsets.only(top: 6), child: Amount(formatNumber(deposit), size: 38, unitSize: 16)),
              const Lab('Le solde se paie à l’arrivée, avant le déchargement.', align: TextAlign.center),
            ],
          ),
        ),
        PaymentTotal(amount: deposit, label: 'Acompte'),
        payerForm(),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: InfoRow(LucideIcons.lock, 'Tu valides le débit sur ton téléphone avec ton code secret Mobile Money. i-fret ne voit jamais ton code.'),
        ),
      ],
    );
  }
}

/// Recherche du transporteur : ondes qui partent du camion.
class RechercheScreen extends StatelessWidget {
  const RechercheScreen({super.key, this.courseRef});
  final String? courseRef;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final store = context.store;
    final course = store.course(courseRef);
    // L'étape vient du serveur (temps réel).
    final s = course.serverStatus;
    // L'acompte se paie sur la course exacte, jamais sur celle du repli de course().
    final unpaid = s == MissionStatus.pendingDeposit && store.courseExact(courseRef) != null;
    final relay = s == MissionStatus.awaitingDecision;
    final over = s == MissionStatus.cancelled || s == MissionStatus.expired;
    Widget ring(double phase) => Loop(
          duration: const Duration(milliseconds: 2400),
          phase: phase,
          builder: (context, t, child) {
            final e = kEase.transform(t);
            return Opacity(opacity: 1 - e, child: Transform.scale(scale: .25 + .75 * e, child: child));
          },
          child: Container(decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: c.lineStrong, width: 1.5))),
        );
    Widget nearby(double phase) => Loop(
          duration: const Duration(milliseconds: 1100),
          phase: phase,
          builder: (context, t, child) => Transform.translate(offset: Offset(0, -3 * (1 - (2 * t - 1).abs())), child: child),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: c.surface, shape: BoxShape.circle, boxShadow: [BoxShadow(color: c.shadow, blurRadius: 12, offset: const Offset(0, 4))]),
            child: const Icon(LucideIcons.truck, size: 18),
          ),
        );
    Widget disc(double inset, Color color) => Positioned.fill(
          child: Padding(padding: EdgeInsets.all(inset), child: DecoratedBox(decoration: BoxDecoration(color: color, shape: BoxShape.circle))),
        );

    final page = Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kContentMax),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 56,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: unpaid
                              ? Tag('Acompte à payer · ${money(course.deposit)}', tone: Tone.warning, icon: LucideIcons.clock, height: 32)
                              : Tag('Acompte payé · ${money(course.deposit)}', tone: Tone.success, icon: LucideIcons.circleCheck, height: 32),
                        ),
                        if (!unpaid) TextLink('Reçu', onTap: () => context.go(R.cRecu, args: course.id ?? course.ref)),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: ExcludeSemantics(
                    child: RepaintBoundary(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: SizedBox(
                            width: 300,
                            height: 300,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Positioned.fill(child: ring(0)),
                                Positioned.fill(child: ring(1 / 3)),
                                Positioned.fill(child: ring(2 / 3)),
                                disc(40, c.fillSoft),
                                disc(90, c.track),
                                Container(
                                  width: 84,
                                  height: 84,
                                  decoration: BoxDecoration(
                                    color: c.primary,
                                    shape: BoxShape.circle,
                                    boxShadow: const [BoxShadow(color: Color(0x291E1E1E), blurRadius: 20, offset: Offset(0, 8))],
                                  ),
                                  child: Icon(LucideIcons.truck, size: 32, color: c.onPrimary),
                                ),
                                Positioned(left: 34, top: 70, child: nearby(0)),
                                Positioned(right: 30, bottom: 84, child: nearby(.36)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [
                      if (s != null) Tag(missionStatusLabel(s), tone: Tone.neutral),
                      Semantics(
                        header: true,
                        liveRegion: true,
                        child: Text(
                          switch (s) {
                            MissionStatus.pendingDeposit => 'Paie l’acompte pour lancer la recherche',
                            MissionStatus.awaitingDecision => 'L’équipe ILT prend le relais',
                            MissionStatus.cancelled => 'Demande annulée',
                            MissionStatus.expired => 'Demande expirée',
                            _ => 'On cherche ton transporteur…',
                          },
                          style: Ts.h1,
                        ),
                      ),
                      Sub(switch (s) {
                        MissionStatus.pendingDeposit => 'Ta demande ${course.ref} est prête. Elle part aux transporteurs dès que ton acompte est confirmé.',
                        MissionStatus.awaitingDecision => 'Aucun transporteur n’a encore accepté ${course.ref}. Notre équipe cherche une solution et te prévient. Tu peux aussi annuler gratuitement : ton acompte est remboursé en entier.',
                        MissionStatus.cancelled || MissionStatus.expired => 'Ta demande ${course.ref} est close. L’acompte payé t’est remboursé.',
                        _ => 'Ta demande ${course.ref} est partie aux transporteurs vérifiés autour de ${course.from.name}. Le premier qui accepte prend la mission.',
                      }),
                      const SizedBox(height: 6),
                      if (unpaid)
                        Cta(
                          'Payer l’acompte',
                          // Le chargeur choisit à nouveau l'opérateur et le numéro à débiter.
                          onTap: () {
                            final account = store.accountOf(Role.chargeur);
                            context.go(R.cPayer, args: PayRequest(missionId: course.id!, purpose: PaymentPurpose.deposit, amount: course.deposit, operator: account.operator, phone: account.phone, label: 'Acompte'));
                          },
                        )
                      else if (over)
                        Cta('Retour à l’accueil', tone: CtaTone.outline, onTap: () => context.home(Role.chargeur)),
                      if (!over) LinkBtn(relay ? 'Annuler gratuitement' : 'Annuler la demande', onTap: () => context.go(R.cAnnulation, args: course.id ?? course.ref)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    // Transporteur trouvé : on passe au suivi dès que le serveur le dit.
    return MissionFollower(courseRef: courseRef, leave: (s) => s.hasDriver || s == MissionStatus.delivered || s == MissionStatus.closed || s == MissionStatus.disputed, child: page);
  }
}
