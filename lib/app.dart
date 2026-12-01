import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'api/backend.dart';
import 'api/config.dart';
import 'api/phone_auth.dart';
import 'api/realtime.dart';
import 'data/store.dart';
import 'routes.dart';
import 'screens/auth.dart';
import 'screens/chargeur/course.dart';
import 'screens/chargeur/course_live.dart';
import 'screens/chargeur/demande.dart';
import 'screens/chargeur/home.dart';
import 'screens/chargeur/paiement.dart';
import 'screens/chat.dart';
import 'screens/chat_entry.dart';
import 'screens/location_gate.dart';
import 'screens/onboarding.dart';
import 'screens/shared.dart';
import 'screens/splash.dart';
import 'screens/transporteur/home.dart';
import 'screens/transporteur/home_live.dart';
import 'screens/transporteur/inscription.dart';
import 'screens/transporteur/mission.dart';
import 'screens/transporteur/mission_live.dart';
import 'services/device.dart';
import 'services/push.dart';
import 'theme/tokens.dart';
import 'widgets/extras.dart';

class IfretApp extends StatefulWidget {
  const IfretApp({super.key, this.backend, this.phoneAuth, this.realtime, this.push});

  /// Serveur à utiliser ; par défaut celui de `DATA_SOURCE=api`, sinon la démonstration.
  final Backend? backend;

  /// Vérification du numéro ; par défaut Firebase (voir [PhoneAuth.fromConfig]).
  final PhoneAuth? phoneAuth;

  /// Temps réel ; par défaut Socket.IO vers le serveur, sauf en test (aucune connexion réseau).
  final Realtime? realtime;

  /// Notifications push ; par défaut Firebase en mode serveur sur téléphone, aucune en
  /// démonstration et en test.
  final PushService? push;

  @override
  State<IfretApp> createState() => _IfretAppState();
}

class _IfretAppState extends State<IfretApp> {
  late final _store = () {
    final api = widget.backend ?? (ApiConfig.enabled ? Backend.fromConfig() : null);
    return AppStore(api: api, phoneAuth: widget.phoneAuth, realtime: widget.realtime ?? (api == null || inTest ? null : SocketRealtime(api.client)));
  }();
  final _net = NetMonitor();
  final _navigator = GlobalKey<NavigatorState>();
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  @override
  void initState() {
    super.initState();
    _net.start();
    // Session expirée ou révoquée : retour au choix du compte.
    _store.onSignedOut = () => _navigator.currentState?.pushNamedAndRemoveUntil(R.compte, (_) => false);
    _store.comms
      ..push = widget.push ?? (_store.live && !inTest && PhoneAuth.firebaseReady ? FirebasePush() : null)
      ..onForegroundPush = _banner
      ..onOpenPush = _openPush;
  }

  void _openPush(PushMessage m) {
    final context = _navigator.currentContext;
    if (context != null) openPush(context, m);
  }

  /// Notification reçue app ouverte : bandeau en bas d'écran, « Voir » ouvre son écran.
  void _banner(PushMessage m) {
    final text = [m.title, m.body].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
    if (text.isEmpty) return;
    _messenger.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text, maxLines: 3), duration: const Duration(seconds: 5), action: SnackBarAction(label: 'Voir', onPressed: () => _openPush(m))));
  }

  /// L'accueil d'un rôle s'affiche : on ouvre la notification qui a lancé l'app, s'il y en a une.
  void _onHome() {
    final m = _store.takePendingPush();
    if (m != null) WidgetsBinding.instance.addPostFrameCallback((_) => _openPush(m));
  }

  @override
  void dispose() {
    _net.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => StoreScope(
        store: _store,
        child: MaterialApp(
          navigatorKey: _navigator,
          scaffoldMessengerKey: _messenger,
          navigatorObservers: [_HomeObserver(_onHome)],
          title: 'i-fret',
          debugShowCheckedModeBanner: false,
          theme: ifretTheme(),
          themeMode: ThemeMode.light,
          locale: const Locale('fr'),
          supportedLocales: const [Locale('fr')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
            // Fond clair partout : icônes de la barre d'état en sombre, sauf sur les écrans noirs.
            value: SystemUiOverlayStyle.dark,
            // Le texte suit le réglage de taille du téléphone, jusqu'à +30 % : au-delà, les écrans denses débordent.
            child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: NetBanner(net: _net, child: child!)),
          ),
          routes: {
            R.splash: (_) => const SplashScreen(),
            R.gate: (_) => const LocationGateScreen(),
            R.onboarding: (_) => const OnboardingScreen(),
            R.compte: (_) => const CompteScreen(),
            R.telephone: (context) => TelephoneScreen(role: context.arg<Role>() ?? Role.chargeur),
            R.code: (context) {
              final (role, phone) = context.arg<(Role, String)>() ?? (Role.chargeur, '');
              return CodeScreen(role: role, phone: phone);
            },
            R.identite: (context) {
              final (role, phone) = context.arg<(Role, String)>() ?? (Role.chargeur, '');
              return IdentiteScreen(role: role, phone: phone);
            },
            R.conditions: (_) => const ConditionsScreen(),
            R.connexion: (context) => ConnexionScreen(phone: context.arg<String>() ?? ''),
            R.oubli: (context) => OubliScreen(phone: context.arg<String>() ?? ''),
            R.oubliCode: (context) => CodeScreen(role: Role.chargeur, phone: context.arg<String>() ?? '', reset: true),
            R.nouveauMdp: (context) => NouveauMdpScreen(phone: context.arg<String>() ?? ''),

            R.infos: (context) => InfosScreen(context.arg<Role>() ?? context.store.role),
            R.comptes: (context) => ComptesScreen(context.arg<Role>() ?? context.store.role),
            R.codeApp: (_) => const CodeAppScreen(),
            R.chat: (context) => ChatScreen(conversationId: context.arg<String>()),

            R.c: (context) => ChargeurShell(initialTab: context.arg<int>() ?? 0),
            R.cTrajet: (_) => const TrajetScreen(),
            R.cMarchandise: (_) => const MarchandiseScreen(),
            R.cVehicule: (_) => const VehiculeScreen(),
            R.cDetails: (_) => const DetailsScreen(),
            R.cRecap: (_) => const RecapScreen(),
            R.cPaiement: (_) => const PaiementScreen(),
            R.cRecherche: (context) => RechercheScreen(courseRef: context.arg<String>()),
            R.cSuivi: (context) => SuiviScreen(courseRef: context.arg<String>()),
            R.cChat: (_) => const ChatScreen(conversationId: 'rodrigue'),
            R.cSolde: (context) => SoldeScreen(courseRef: context.arg<String>()),
            R.cNotation: (context) => NotationScreen(Role.chargeur, courseRef: context.arg<String>()),
            R.cRecu: (context) => RecuScreen(courseRef: context.arg<String>()),
            R.cAnnulation: (context) => AnnulationScreen(courseRef: context.arg<String>()),
            R.cAdresses: (_) => const AdressesScreen(),
            R.cAdresse: (context) => AdresseScreen(address: context.arg<SavedAddress>()),
            R.cSignalement: (_) => const SignalementScreen(Role.chargeur),
            R.cSignalements: (_) => const SignalementsScreen(Role.chargeur),
            R.cParametres: (_) => const ParametresScreen(Role.chargeur),
            R.cNotifications: (_) => const NotificationsScreen(Role.chargeur),
            R.cAide: (_) => const AideScreen(Role.chargeur),
            R.cCourse: (context) => CourseEntryScreen(missionId: context.arg<String>()),
            R.cMontantDu: (_) => const MontantDuScreen(),
            R.cPaiementEnCours: (context) {
              final request = context.arg<PayRequest>();
              // Lien direct sans paiement : rien à suivre, retour à l'accueil.
              return request == null ? const ChargeurShell() : PaiementEnCoursScreen(request: request);
            },
            R.cPayer: (context) {
              final request = context.arg<PayRequest>();
              return request == null ? const ChargeurShell() : PayerScreen(request: request);
            },
            R.cSoldeCode: (context) => SoldeCodeScreen(courseRef: context.arg<String>()),
            R.cAjustement: (context) => AjustementScreen(courseRef: context.arg<String>()),
            R.cReclamation: (context) => ReclamationScreen(courseRef: context.arg<String>()),

            R.tVehicule: (context) => TVehiculeScreen(editing: context.arg<bool>() ?? false),
            R.tDossier: (context) => TDossierScreen(editing: context.arg<bool>() ?? false),
            R.tAttente: (_) => const TAttenteScreen(),
            R.t: (context) => TransporteurShell(initialTab: context.arg<int>() ?? 0),
            R.tMission: (context) => TMissionScreen(dispatchId: context.arg<String>()),
            R.tChargement: (_) => const TChargementScreen(),
            R.tArrivee: (_) => const TArriveeScreen(),
            R.tLivraison: (_) => const TLivraisonScreen(),
            R.tNotation: (context) => context.store.live ? TNotationLiveScreen(missionId: context.arg<String>()) : const NotationScreen(Role.transporteur),
            R.tSignalement: (_) => const SignalementScreen(Role.transporteur),
            R.tSignalements: (_) => const SignalementsScreen(Role.transporteur),
            R.legal: (_) => const LegalScreen(),
            R.tParametres: (_) => const ParametresScreen(Role.transporteur),
            R.tNotifications: (_) => const NotificationsScreen(Role.transporteur),
            R.tAide: (_) => const AideScreen(Role.transporteur),
            R.tSoldeQr: (_) => const SoldeQrScreen(),
            R.tAjustement: (_) => const TAjustementScreen(),
            R.tAnnulation: (_) => const TAnnulationScreen(),
            R.tRetrait: (_) => const RetraitScreen(),
            R.tReleve: (_) => const ReleveScreen(),
          },
          // Écran pas encore branché (ex. cible d'une notification d'un nouveau type) : l'accueil du rôle.
          onUnknownRoute: (settings) => MaterialPageRoute(
            settings: RouteSettings(name: settings.name),
            builder: (context) => context.store.role == Role.chargeur ? const ChargeurShell() : const TransporteurShell(),
          ),
        ),
      );
}

/// Prévient quand l'accueil d'un rôle ([R.c] ou [R.t]) devient l'écran affiché.
class _HomeObserver extends NavigatorObserver {
  _HomeObserver(this.onHome);
  final VoidCallback onHome;

  void _check(Route<dynamic>? route) {
    final name = route?.settings.name;
    if (name == R.c || name == R.t) onHome();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _check(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _check(newRoute);
}
