import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/backend.dart' show ApiException;
import '../../data/store.dart';
import '../../routes.dart';
import '../../services/device.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand.dart';
import '../../widgets/extras.dart';
import '../../widgets/forms.dart';
import '../../widgets/layout.dart';
import '../../widgets/ui.dart';

// Inscription du transporteur : véhicule, documents, puis attente de la vérification ILT.
// Les deux premiers écrans servent aussi, depuis le profil, à mettre à jour le dossier.

/// Véhicule du transporteur.
class TVehiculeScreen extends StatefulWidget {
  const TVehiculeScreen({super.key, this.editing = false});

  /// Ouvert depuis le profil : pas d'étapes, on enregistre et on revient.
  final bool editing;

  @override
  State<TVehiculeScreen> createState() => _TVehiculeScreenState();
}

class _TVehiculeScreenState extends State<TVehiculeScreen> {
  bool _tried = false;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final plateError = requiredError(store.plate, 'Indique la plaque.');
    final capacityError = (int.tryParse(store.capacity) ?? 0) <= 0 ? 'Indique la capacité.' : null;
    final photosError = store.vehiclePhotos.isEmpty ? 'Ajoute au moins une photo du véhicule.' : null;

    Widget option(Vehicle v) => Expanded(
          child: Opt(
            selected: v == store.vehicle,
            onTap: () => store.update(() => store.vehicle = v),
            padding: const EdgeInsets.all(12),
            child: Column(
              spacing: 6,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Expanded(child: Text(v == Vehicle.semi ? v.name : v.short, maxLines: 1, overflow: TextOverflow.ellipsis, style: Ts.b)),
                    Rad(v == store.vehicle),
                  ],
                ),
                VehicleImg(v, width: null, height: 58, imageWidth: 92),
              ],
            ),
          ),
        );
    return Screen(
      top: TopBar(widget.editing ? 'Mon véhicule' : 'Inscription transporteur'),
      steps: widget.editing ? null : const StepHeader(4, 5, 'Véhicule'),
      padding: const EdgeInsets.all(16),
      foot: [
        AsyncCta(
          widget.editing ? 'Enregistrer' : 'Continuer',
          validate: () {
            setState(() => _tried = true);
            return plateError == null && capacityError == null && photosError == null;
          },
          action: () async {
            await store.saveVehicle();
            if (!context.mounted) return;
            if (!widget.editing) return context.go(R.tDossier);
            toast(context, 'Véhicule enregistré');
            Navigator.pop(context);
          },
        ),
      ],
      children: [
        const Heading('Ton véhicule', sub: 'C’est lui qui décide des missions que tu reçois.'),
        Column(
          spacing: 10,
          children: [
            Row(spacing: 10, children: [option(Vehicle.tricycle), option(Vehicle.van)]),
            Row(spacing: 10, children: [option(Vehicle.truck), option(Vehicle.semi)]),
          ],
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Expanded(
              flex: 3,
              child: IfTextField(label: 'Plaque', initialValue: store.plate, placeholder: 'AB 1234 RB', error: _tried ? plateError : null, onChanged: (v) => setState(() => store.plate = v.toUpperCase())),
            ),
            Expanded(
              flex: 2,
              child: IfTextField(
                label: 'Capacité',
                initialValue: store.capacity,
                suffix: 't',
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
                error: _tried ? capacityError : null,
                onChanged: (v) => setState(() => store.capacity = v),
              ),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            const Text('Photos du véhicule', style: Ts.b),
            PhotoStrip(store.vehiclePhotos, max: 4, onChanged: () => store.update(() {})),
            if (_tried && photosError != null)
              Text(photosError, style: Ts.small.copyWith(fontWeight: FontWeight.w600, color: context.c.danger))
            else
              const Lab('Avant, arrière, côté et plateau. La plaque doit être lisible.'),
          ],
        ),
      ],
    );
  }
}

/// Pièces du dossier, par type du serveur.
const _documents = {
  'ID_CARD': (LucideIcons.idCard, 'Pièce d’identité', 'CNI ou passeport · recto verso'),
  'DRIVING_LICENSE': (LucideIcons.badgeCheck, 'Permis de conduire', 'Avec sa date d’expiration'),
  'SELFIE': (LucideIcons.scanFace, 'Photo de toi', 'Visage bien visible, sans lunettes'),
  'VEHICLE_REGISTRATION': (LucideIcons.fileText, 'Carte grise', 'Au nom du propriétaire du véhicule'),
  'INSURANCE': (LucideIcons.shieldCheck, 'Assurance du véhicule', 'En cours de validité'),
  'TECHNICAL_INSPECTION': (LucideIcons.scrollText, 'Visite technique', 'Dernier contrôle'),
  'ANATT_AUTHORIZATION': (LucideIcons.stamp, 'Autorisation ANaTT', 'Obligatoire pour les camions et semi-remorques'),
};

/// Motifs de refus des pièces, tels que le serveur les code.
const _rejections = {
  'BLURRY_PHOTO': 'photo floue',
  'EXPIRED': 'pièce expirée',
  'NAME_MISMATCH': 'le nom ne correspond pas',
  'UNREADABLE': 'illisible',
  'WRONG_DOCUMENT': 'ce n’est pas la bonne pièce',
  'OTHER': 'à reprendre',
};

/// Pièces du dossier : chaque pièce se photographie depuis l'application.
class TDossierScreen extends StatefulWidget {
  const TDossierScreen({super.key, this.editing = false});
  final bool editing;

  @override
  State<TDossierScreen> createState() => _TDossierScreenState();
}

class _TDossierScreenState extends State<TDossierScreen> {
  bool _tried = false;

  /// Pièces en cours d'envoi au serveur.
  final _sending = <String>{};

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final added = store.documents;
    final required = store.requiredDocuments;
    final done = store.documentsDone;
    final missing = required.length - done;
    final payout = store.accountsOf(Role.transporteur).where((a) => a.isDefault).firstOrNull ?? store.accountsOf(Role.transporteur).firstOrNull;
    final payoutMissing = store.live && payout == null;

    Future<void> capture(String type) async {
      final path = await pickPhoto(context);
      if (path == null || !context.mounted) return;
      String? expiresAt;
      if (store.live && expiringDocuments.contains(type)) {
        final now = DateTime.now();
        final date = await showDatePicker(
          context: context,
          helpText: 'Date d’expiration de la pièce',
          firstDate: now.add(const Duration(days: 1)),
          initialDate: now.add(const Duration(days: 365)),
          lastDate: DateTime(now.year + 30),
        );
        if (date == null || !context.mounted) return;
        expiresAt = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      }
      setState(() => _sending.add(type));
      try {
        await store.addDocument(type, path, expiresAt: expiresAt);
      } on ApiException catch (e) {
        if (context.mounted) toast(context, e.userMessage);
      } finally {
        if (mounted) setState(() => _sending.remove(type));
      }
    }

    return Screen(
      top: TopBar(widget.editing ? 'Mes documents' : 'Inscription transporteur'),
      steps: widget.editing ? null : const StepHeader(5, 5, 'Documents'),
      padding: const EdgeInsets.all(16),
      gap: 10,
      foot: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Lab('$done pièces sur ${required.length}'),
              SizedBox(width: 120, child: ProgressBar(done / required.length)),
            ],
          ),
        ),
        if (_tried && missing == 0 && payoutMissing)
          Semantics(
            liveRegion: true,
            child: Text('Ajoute le numéro Mobile Money qui recevra tes versements.', style: Ts.small.copyWith(fontWeight: FontWeight.w600, color: context.c.danger)),
          ),
        if (_tried && missing > 0)
          Semantics(
            liveRegion: true,
            child: Text(
              missing == 1 ? 'Il manque encore 1 pièce : ILT ne vérifie qu’un dossier complet.' : 'Il manque encore $missing pièces : ILT ne vérifie qu’un dossier complet.',
              style: Ts.small.copyWith(fontWeight: FontWeight.w600, color: context.c.danger),
            ),
          ),
        if (widget.editing)
          Cta('Terminé', onTap: () => Navigator.pop(context))
        else
          AsyncCta(
            'Envoyer mon dossier',
            validate: () {
              setState(() => _tried = true);
              return missing == 0 && !payoutMissing && _sending.isEmpty;
            },
            action: () async {
              await store.submitDossier();
              if (context.mounted) context.reset(R.tAttente);
            },
          ),
      ],
      children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 4),
          child: Heading('Tes documents', sub: 'Une photo nette de chaque pièce. ILT les vérifie avant d’ouvrir ton compte.'),
        ),
        for (final type in required)
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Li(
              icon: _documents[type]!.$1,
              title: _documents[type]!.$2,
              subtitle: store.rejectedDocuments.containsKey(type) ? 'Refusée par ILT : ${_rejections[store.rejectedDocuments[type]] ?? 'à reprendre'}' : _documents[type]!.$3,
              padding: EdgeInsets.zero,
              trailing: _sending.contains(type)
                  ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                  : added.contains(type)
                      ? Tag('Ajouté', tone: Tone.success, icon: LucideIcons.check, onTap: () => capture(type))
                      : Tag(store.rejectedDocuments.containsKey(type) ? 'Reprendre' : 'Ajouter', tone: Tone.dark, icon: LucideIcons.camera, onTap: () => capture(type)),
            ),
          ),
        if (store.live)
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            onTap: () => context.go(R.comptes, args: Role.transporteur),
            child: Li(
              icon: LucideIcons.wallet,
              title: 'Compte de versement',
              subtitle: payout == null ? 'Le numéro Mobile Money qui reçoit tes gains' : '${mobileMoney[payout.operator]} · ${formatPhone(payout.phone)}',
              padding: EdgeInsets.zero,
              trailing: payout == null ? const Tag('Ajouter', tone: Tone.dark, icon: LucideIcons.plus) : const Tag('Ajouté', tone: Tone.success, icon: LucideIcons.check),
            ),
          ),
        const Padding(padding: EdgeInsets.all(4), child: InfoRow(LucideIcons.lock, 'Tes documents ne sont vus que par l’équipe ILT. Touche une pièce ajoutée pour la reprendre.')),
      ],
    );
  }
}

/// Dossier envoyé, en attente de vérification.
class TAttenteScreen extends StatefulWidget {
  const TAttenteScreen({super.key});

  @override
  State<TAttenteScreen> createState() => _TAttenteScreenState();
}

class _TAttenteScreenState extends State<TAttenteScreen> {
  /// Redemande l'état du dossier ; validé, il ouvre l'accueil.
  Future<void> _refresh() async {
    final store = context.store;
    await store.loadCarrier();
    if (!mounted) return;
    final status = store.carrierStatus;
    if (status == 'ACTIVE') return context.home(Role.transporteur);
    if (status == 'DRAFT' || status == 'CHANGES_REQUESTED') return;
    toast(context, 'Ton dossier est toujours en cours de vérification.');
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final status = store.carrierStatus;
    final changes = status == 'CHANGES_REQUESTED' || status == 'DRAFT';
    final closed = status == 'REJECTED' || status == 'SUSPENDED';
    final reason = store.verificationReason;
    final hours = store.verificationHours;
    final (title, text, tag) = switch (status) {
      'REJECTED' => ('Dossier refusé', 'ILT n’a pas pu valider ton dossier. Contacte l’assistance pour en savoir plus.', 'Refusé'),
      'SUSPENDED' => ('Compte suspendu', 'Ton compte transporteur est suspendu. Contacte l’assistance ILT.', 'Suspendu'),
      'CHANGES_REQUESTED' || 'DRAFT' => ('Dossier à compléter', 'ILT a besoin que tu reprennes certaines pièces avant de valider ton compte.', 'À compléter'),
      _ => ('ILT vérifie ton dossier', 'On te prévient par SMS dès que c’est fait. Tu recevras tes premières missions juste après.', 'Dossier envoyé'),
    };
    return Screen(
      top: SizedBox(
        height: 56,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Logo(height: 28),
              Tag('Aide', tone: Tone.outline, icon: LucideIcons.headset, height: 36, onTap: () => context.go(R.tAide)),
            ],
          ),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
      gap: 16,
      foot: [
        if (!store.live)
          // Aperçu de la maquette : en production, la validation arrive d'ILT.
          Cta(
            'Aperçu : dossier validé',
            tone: CtaTone.outline,
            onTap: () {
              store.update(() => store.dossierValidated = true);
              context.home(Role.transporteur);
            },
          )
        else if (changes)
          Cta('Compléter mon dossier', onTap: () => context.go(R.tDossier))
        else if (!closed)
          AsyncCta('Actualiser', tone: CtaTone.outline, icon: LucideIcons.refreshCw, action: _refresh),
      ],
      children: [
        AppCard(
          tone: CardTone.yellow,
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Ic(changes || closed ? LucideIcons.fileWarning : LucideIcons.shieldCheck, bg: Colors.white),
              Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(header: true, child: Text(title, style: Ts.h1))),
              Text(text),
              if (reason != null && reason.isNotEmpty && (changes || closed)) Text('Motif : $reason', style: Ts.b),
              Padding(padding: const EdgeInsets.only(top: 6), child: Tag(tag, tone: Tone.dark)),
            ],
          ),
        ),
        AppCard(
          child: Column(
            spacing: 16,
            children: [
              CheckStep(const Ck.done(), 'Compte et véhicule', '${store.vehicle.name} · ${store.plate}'),
              CheckStep(changes ? const Ck.now() : const Ck.done(), 'Documents reçus', '${store.live ? store.documentsDone : 5} pièces sur ${store.live ? store.requiredDocuments.length : 5}'),
              CheckStep(changes ? const Ck.todo() : const Ck.now(), 'Vérification par ILT', changes ? 'En attente de tes pièces' : 'En cours'),
              const CheckStep(Ck.todo(), 'Compte activé', 'Tu pourras passer en ligne'),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Lab(store.live ? 'Délai habituel : moins de $hours h les jours ouvrés.' : 'Délai habituel : moins de 24 h les jours ouvrés.'),
        ),
      ],
    );
  }
}
