import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../data/store.dart';
import '../../routes.dart';
import '../../services/position.dart';
import '../../widgets/layout.dart';
import '../shared.dart';
import 'home_live.dart';
import 'labels.dart';

/// Coque du transporteur : Accueil, Missions, bouton de disponibilité, Gains, Profil.
class TransporteurShell extends StatefulWidget {
  const TransporteurShell({super.key, this.initialTab = 0});
  final int initialTab;

  @override
  State<TransporteurShell> createState() => _TransporteurShellState();
}

class _TransporteurShellState extends State<TransporteurShell> with WidgetsBindingObserver {
  late int _tab = widget.initialTab;
  AppStore? _store;

  void _go(int tab) => setState(() => _tab = tab);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = context.store;
    if (_store != null) return;
    _store = store;
    // Positions envoyées tant que l'app est au premier plan.
    store.startTracking(devicePosition);
    // Au lancement, la mission en cours reprend là où elle en était.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final current = store.driving.current;
      if (!mounted || store.driving.resumed || current == null || !store.driving.inProgress) return;
      store.driving.resumed = true;
      context.go(liveMissionRoute(current.status));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final store = _store;
    if (store == null) return;
    if (state == AppLifecycleState.resumed) {
      store.pauseTracking(false);
      // Des offres ont pu arriver ou disparaître pendant l'absence.
      store.loadOffers().catchError((Object _) {});
      store.loadAvailability().catchError((Object _) {});
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      store.pauseTracking(true);
      stopPositionFeed();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final store = _store;
    if (store != null) {
      // Une autre coque (retour à l'accueil) a pu reprendre le suivi : on ne coupe le GPS qu'au dernier.
      store.stopTracking();
      if (!store.driving.tracking) stopPositionFeed();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store..role = Role.transporteur;
    return RoleShell(
      index: _tab,
      onIndex: _go,
      items: const [(LucideIcons.house, 'Accueil'), (LucideIcons.truck, 'Missions'), (LucideIcons.wallet, 'Gains'), (LucideIcons.user, 'Profil')],
      centerIcon: LucideIcons.power,
      centerLabel: store.online ? 'Disponibilité : en ligne' : 'Disponibilité : hors ligne',
      centerOn: store.online,
      onCenter: () => toggleAvailability(context),
      pages: [LiveAccueil(onTab: _go), const LiveMissions(), const LiveGains(), const ProfilTab(Role.transporteur)],
    );
  }
}
