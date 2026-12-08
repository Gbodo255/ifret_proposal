import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/backend.dart' show ApiException;
import '../../data/store.dart';
import '../../routes.dart';
import '../../theme/tokens.dart';
import '../../widgets/extras.dart';
import '../../widgets/forms.dart';
import '../../widgets/layout.dart';
import '../../widgets/map.dart';
import '../../widgets/ui.dart';

// Adresses enregistrées du chargeur. Le suivi, le solde, le reçu et l'annulation d'une course
// sont dans `course_live.dart`.

/// Adresses enregistrées, avec recherche.
class AdressesScreen extends StatefulWidget {
  const AdressesScreen({super.key});

  @override
  State<AdressesScreen> createState() => _AdressesScreenState();
}

class _AdressesScreenState extends State<AdressesScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final all = context.store.addresses.where((a) => q.isEmpty || '${a.label} ${a.place.detail} ${a.contact}'.toLowerCase().contains(q)).toList();
    Widget group(String label, AddressKind kind) {
      final items = all.where((a) => a.kind == kind).toList();
      if (items.isEmpty) return const SizedBox.shrink();
      return Labeled(
        label,
        child: Grp([
          for (final a in items)
            SetRow(
              icon: kind == AddressKind.pickup ? LucideIcons.building2 : LucideIcons.mapPin,
              title: a.label,
              subtitle: a.contact.isEmpty ? a.place.detail : '${a.place.detail} · contact : ${a.contact}',
              badge: a.isDefault ? const Tag('Par défaut', tone: Tone.neutral, height: 20) : null,
              chevron: true,
              onTap: () => context.go(R.cAdresse, args: a),
            ),
        ]),
      );
    }

    return Screen(
      top: const TopBar('Mes adresses'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      foot: [Cta('Ajouter une adresse', icon: LucideIcons.plus, onTap: () => context.go(R.cAdresse))],
      children: [
        SearchBox('Chercher une adresse', onChanged: (v) => setState(() => _query = v)),
        if (all.isEmpty)
          EmptyCard(LucideIcons.mapPin, 'Aucune adresse', q.isEmpty ? 'Ajoute tes lieux habituels pour gagner du temps.' : 'Rien ne correspond à « $_query ».')
        else ...[
          group('Chargement', AddressKind.pickup),
          group('Livraison', AddressKind.dropoff),
        ],
        const Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: Lab('Une adresse enregistrée se choisit en un geste quand tu crées une demande.')),
      ],
    );
  }
}

/// Ajout ou modification d'une adresse.
class AdresseScreen extends StatefulWidget {
  const AdresseScreen({super.key, this.address});

  /// Nul : nouvelle adresse.
  final SavedAddress? address;

  @override
  State<AdresseScreen> createState() => _AdresseScreenState();
}

class _AdresseScreenState extends State<AdresseScreen> {
  late String _label = widget.address?.label ?? '';
  late String _contact = widget.address?.contact ?? '';
  late AddressKind _kind = widget.address?.kind ?? AddressKind.pickup;
  late Place? _place = widget.address?.place;
  late bool _default = widget.address?.isDefault ?? false;
  bool _tried = false;

  Future<void> _save() async {
    await context.store.saveAddress(widget.address, label: _label.trim(), place: _place!, kind: _kind, contact: _contact.trim(), isDefault: _default);
    if (!mounted) return;
    toast(context, 'Adresse enregistrée');
    Navigator.pop(context);
  }

  Future<void> _delete() async {
    final store = context.store;
    final ok = await confirm(context, title: 'Supprimer cette adresse ?', text: '« ${widget.address!.label} » ne sera plus proposée dans tes demandes.', action: 'Supprimer', danger: true);
    if (!ok || !mounted) return;
    try {
      await store.deleteAddress(widget.address!);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.userMessage);
      return;
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final labelError = requiredError(_label, 'Donne un nom à cette adresse.');
    final placeError = _place == null ? 'Place l’adresse sur la carte.' : null;
    return Screen(
      top: TopBar(widget.address == null ? 'Nouvelle adresse' : 'Modifier l’adresse'),
      gap: 16,
      foot: [
        AsyncCta(
          'Enregistrer',
          validate: () {
            setState(() => _tried = true);
            return labelError == null && placeError == null;
          },
          action: _save,
        ),
        if (widget.address != null) LinkBtn('Supprimer cette adresse', icon: LucideIcons.trash2, color: c.danger, onTap: _delete),
      ],
      children: [
        IfTextField(label: 'Nom de l’adresse', placeholder: 'Entrepôt, boutique, chantier…', initialValue: _label, error: _tried ? labelError : null, onChanged: (v) => setState(() => _label = v)),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            const Text('Cette adresse sert pour', style: TextStyle(fontWeight: FontWeight.w500)),
            Seg(
              options: const ['Le chargement', 'La livraison'],
              value: _kind == AddressKind.pickup ? 'Le chargement' : 'La livraison',
              onChanged: (o) => setState(() => _kind = o == 'Le chargement' ? AddressKind.pickup : AddressKind.dropoff),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            const Text('Emplacement', style: TextStyle(fontWeight: FontWeight.w500)),
            FieldBox(
              height: 56,
              muted: _place == null,
              onTap: () async {
                final picked = await pickPlace(context, title: 'Emplacement de l’adresse', initial: _place);
                if (picked != null) setState(() => _place = picked);
              },
              children: [
                const Icon(LucideIcons.mapPinned),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_place?.name ?? 'Choisir sur la carte', maxLines: 1, overflow: TextOverflow.ellipsis, style: _place == null ? null : Ts.b),
                      if (_place != null && _place!.detail.isNotEmpty) Lab(_place!.detail, maxLines: 1),
                    ],
                  ),
                ),
                const Icon(LucideIcons.chevronRight, size: 18),
              ],
            ),
            if (_tried && placeError != null) Text(placeError, style: Ts.small.copyWith(fontWeight: FontWeight.w600, color: c.danger)),
          ],
        ),
        IfTextField(label: 'Contact sur place (facultatif)', placeholder: 'Nom de la personne à demander', icon: LucideIcons.user, initialValue: _contact, onChanged: (v) => _contact = v),
        Row(
          spacing: 12,
          children: [
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Text('Adresse par défaut', style: Ts.b), Lab('Proposée en premier dans tes nouvelles demandes')],
              ),
            ),
            Sw(value: _default, label: 'Adresse par défaut', onChanged: (v) => setState(() => _default = v)),
          ],
        ),
      ],
    );
  }
}
