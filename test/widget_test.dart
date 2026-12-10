// Écrans de l'application face au faux serveur : chaque écran se construit sans débordement,
// l'animation d'entrée, la carte, et les contrôles des formulaires. Les parcours complets
// (commande, paiement, mission, messagerie) sont dans test/api.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_places_autocomplete_widgets/address_autocomplete_widgets.dart' as google;
import 'package:ifret/app.dart';
import 'package:ifret/data/store.dart';
import 'package:ifret/routes.dart';
import 'package:ifret/services/device.dart';
import 'package:ifret/services/place_autocomplete.dart';
import 'package:ifret/widgets/brand.dart';
import 'package:ifret/widgets/map.dart' show mapKey, placeAutocompleteForTesting;
import 'package:ifret/widgets/ui.dart' show Cta;

import 'api/fake_server.dart';
import 'support/fakes.dart';
import 'support/places.dart';

/// Toutes les routes sans argument, pour vérifier que chaque écran se construit sans débordement.
const _routes = [
  R.splash, R.gate, R.onboarding, R.compte, R.telephone, R.code, R.identite, R.conditions,
  R.connexion, R.oubli, R.oubliCode, R.nouveauMdp,
  R.infos, R.comptes, R.codeApp,
  R.c, R.cTrajet, R.cMarchandise, R.cVehicule, R.cDetails, R.cRecap, R.cPaiement, R.cRecherche, R.cSuivi,
  R.cSolde, R.cNotation, R.cAdresses, R.cAdresse, R.cSignalement, R.cParametres, R.cNotifications, R.cAide,
  R.tVehicule, R.tDossier, R.tAttente, R.t, R.tMission, R.tChargement, R.tArrivee, R.tLivraison, R.tNotation,
  R.tSignalement, R.tParametres, R.tNotifications, R.tAide,
];

/// Petit téléphone, téléphone de la maquette, tablette portrait, bureau.
const _sizes = [Size(320, 568), Size(390, 844), Size(768, 1024), Size(1280, 800)];

/// Avance le temps par petits pas : les animations en boucle empêchent d'attendre « la fin ».
Future<void> _wait(WidgetTester tester, [int ms = 1600]) async {
  for (var t = 0; t < ms; t += 200) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Laisse aboutir un appel au faux serveur (vraies attentes asynchrones), puis redessine.
Future<T> _run<T>(WidgetTester tester, Future<T> call) async {
  final result = await tester.runAsync(() => call);
  await _wait(tester, 400);
  return result as T;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await _wait(tester);
}

/// Démarre l'application face à [server], directement sur [route]. Avec [signIn], le compte
/// du faux serveur est connecté d'abord.
Future<NavigatorState> _open(
  WidgetTester tester,
  String route, {
  FakeServer? server,
  bool signIn = true,
  Object? args,
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final api = server ?? FakeServer(profile: 'SHIPPER');
  await tester.pumpWidget(IfretApp(backend: api.backend(), realtime: FakeRealtime(), phoneAuth: FakePhoneAuth()));
  final navigator = tester.state<NavigatorState>(find.byType(Navigator));
  if (signIn) await _run(tester, _store(tester).login('0197000012', 'motdepasse'));
  navigator.pushNamedAndRemoveUntil(route, (_) => false, arguments: args);
  await _wait(tester, 1000);
  return navigator;
}

AppStore _store(WidgetTester tester) => tester.element(find.byType(Navigator)).store;

class _FakeAutocomplete implements PlaceAutocomplete {
  final queries = <String>[];
  Completer<void>? pendingSearch;
  Completer<void>? pendingDetails;
  bool fail = false;
  bool failDetails = false;

  @override
  Future<List<google.Suggestion>> search(String query) async {
    queries.add(query);
    if (pendingSearch != null) await pendingSearch!.future;
    if (fail) throw const PlaceAutocompleteException('La recherche d’adresses est indisponible. Réessaie dans un instant.');
    if (query == 'introuvable') return [];
    return [
      google.Suggestion('dantokpa', 'Marché Dantokpa', mainText: 'Marché Dantokpa', secondaryText: 'Cotonou'),
      google.Suggestion('arzeke', 'Marché Arzèkè', mainText: 'Marché Arzèkè', secondaryText: 'Parakou'),
    ].where((suggestion) => suggestion.description.toLowerCase().contains(query.toLowerCase())).toList();
  }

  @override
  Future<Place> resolve(google.Suggestion suggestion) async {
    if (pendingDetails != null) await pendingDetails!.future;
    if (failDetails) throw const PlaceAutocompleteException('Impossible de récupérer cette adresse. Réessaie.');
    return suggestion.placeId == 'arzeke'
        ? const Place('Marché Arzèkè', 'Parakou', 9.34, 2.63)
        : const Place('Marché Dantokpa', 'Cotonou', 6.37, 2.43);
  }
}

_FakeAutocomplete _useAutocomplete() {
  final fake = _FakeAutocomplete();
  placeAutocompleteForTesting = fake;
  addTearDown(() => placeAutocompleteForTesting = null);
  return fake;
}

void main() {
  // Sans la vraie police, le texte de test est bien plus large et tout déborde à tort.
  setUpAll(() async {
    final loader = FontLoader('WorkSans');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold', 'BlackItalic']) {
      loader.addFont(File('assets/fonts/WorkSans-$weight.ttf').readAsBytes().then((b) => ByteData.sublistView(b)));
    }
    await loader.load();
  });

  setUp(() => testPosition = TestPlaces.cotonou);
  tearDown(() => testPosition = null);

  group('formats', () {
    test('formatPhone groupe les 10 chiffres par paires', () {
      expect(formatPhone('0197000012'), '01 97 00 00 12');
      expect(formatPhone('019'), '01 9');
      expect(formatPhone('01 97-00.00 12 99'), '01 97 00 00 12');
    });

    test('formatNumber et money groupent par milliers', () {
      expect(formatNumber(8000), '8\u202f000');
      expect(money(108000), '108\u202f000 FCFA');
      expect(formatNumber(40), '40');
    });

    test('le véhicule conseillé suit le poids', () {
      expect(Vehicle.forWeight(800), Vehicle.van);
      expect(Vehicle.forWeight(8000), Vehicle.truck);
      expect(Vehicle.forWeight(45000), Vehicle.semi);
    });
  });

  for (final size in _sizes) {
    for (final scale in const [1.0, 1.3]) {
      testWidgets('tous les écrans tiennent en ${size.width.toInt()}×${size.height.toInt()}, texte ×$scale', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final navigator = await _open(tester, R.compte, size: size);
        final failures = <String>[];
        for (final route in _routes) {
          navigator.pushNamedAndRemoveUntil(route, (_) => false);
          await _wait(tester, 800);
          final error = tester.takeException();
          if (error != null) failures.add('$route : ${'$error'.split('\n').first}');
        }
        expect(failures, isEmpty);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('l’animation d’entrée mène à l’onboarding', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(IfretApp(backend: FakeServer().backend(), realtime: FakeRealtime(), phoneAuth: FakePhoneAuth()));
    // Animation de 4,6 s, puis changement d'écran : on laisse une marge.
    await _wait(tester, 5600);
    expect(find.text('Passer'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sur grand écran, la carte du trajet occupe toute la hauteur', (tester) async {
    await _open(tester, R.cTrajet, size: const Size(1280, 800));
    expect(tester.getSize(find.byType(MapView)).height, 800);
  });

  testWidgets('carte Google : affichage, recherche mobile et choix d’un lieu', (tester) async {
    // Seul test qui passe par la vraie carte ; sans vue native en test, elle laisse un fond à sa place.
    final autocomplete = _useAutocomplete();
    hasLiveMap = true;
    addTearDown(() => hasLiveMap = false);
    final server = FakeServer(profile: 'SHIPPER');
    await _open(tester, R.cTrajet, server: server);
    expect(find.byKey(mapKey), findsOneWidget);

    // Lieu de livraison cherché au clavier : la recherche utilise le fournisseur mobile.
    // Chargement et livraison sont vides : le second champ est la livraison.
    await _tap(tester, 'Choisir sur la carte');
    await tester.enterText(find.byType(TextField).last, 'Arzèkè');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await _wait(tester);
    expect(autocomplete.queries, ['Arzèkè']);
    expect(server.calls, isNot(contains('GET geo/search')));
    await _tap(tester, 'Confirmer ce lieu');
    expect(_store(tester).draft.dropoff?.name, 'Marché Arzèkè');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('adresses : suggestions après 350 ms, choix explicite du lieu', (tester) async {
    final autocomplete = _useAutocomplete();
    final server = FakeServer(profile: 'SHIPPER');
    await _open(tester, R.cTrajet, server: server);
    await _tap(tester, 'Choisir sur la carte');
    final search = find.byType(TextField).last;
    await tester.enterText(search, 'ma');
    await tester.pump(const Duration(milliseconds: 400));
    expect(autocomplete.queries, isEmpty);
    await tester.enterText(search, 'mar');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(search, 'marché');
    await tester.pump(const Duration(milliseconds: 349));
    expect(autocomplete.queries, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(autocomplete.queries, ['marché']);
    expect(server.calls, isNot(contains('GET geo/search')));
    expect(find.text('Marché Dantokpa'), findsOneWidget);
    expect(find.text('Marché Arzèkè'), findsOneWidget);
    expect(_store(tester).draft.dropoff, isNull);
    await _tap(tester, 'Marché Arzèkè');
    await _tap(tester, 'Confirmer ce lieu');
    expect(_store(tester).draft.dropoff?.name, 'Marché Arzèkè');
    expect(_store(tester).draft.dropoff?.lat, 9.34);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('adresses : effacer la saisie ignore une réponse encore en cours', (tester) async {
    final autocomplete = _useAutocomplete()..pendingSearch = Completer<void>();
    await _open(tester, R.cTrajet);
    await _tap(tester, 'Choisir sur la carte');
    final search = find.byType(TextField).last;
    await tester.enterText(search, 'marché');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(autocomplete.queries, ['marché']);
    await tester.enterText(search, '');
    autocomplete.pendingSearch!.complete();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('Marché Dantokpa'), findsNothing);
    expect(find.text('Recherche d’adresses…'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('adresses : absence de résultat et panne du service sont distinctes', (tester) async {
    final autocomplete = _useAutocomplete();
    await _open(tester, R.cTrajet);
    await _tap(tester, 'Choisir sur la carte');
    final search = find.byType(TextField).last;
    await tester.enterText(search, 'introuvable');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('Aucune adresse trouvée. Déplace la carte pour placer l’épingle.'), findsOneWidget);
    autocomplete.fail = true;
    await tester.enterText(search, 'port');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('La recherche d’adresses est indisponible. Réessaie dans un instant.'), findsOneWidget);
    expect(find.text('Aucune adresse trouvée. Déplace la carte pour placer l’épingle.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('adresses : une réponse de détail tardive ne remplace pas une nouvelle saisie', (tester) async {
    final autocomplete = _useAutocomplete()..pendingDetails = Completer<void>();
    await _open(tester, R.cTrajet);
    await _tap(tester, 'Choisir sur la carte');
    final search = find.byType(TextField).last;
    await tester.enterText(search, 'marché');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    await tester.tap(find.text('Marché Arzèkè'));
    await tester.pump();
    expect(tester.widget<Cta>(find.byWidgetPredicate((w) => w is Cta && w.text == 'Confirmer ce lieu')).busy, isTrue);
    await tester.enterText(search, '');
    autocomplete.pendingDetails!.complete();
    await tester.pump();
    expect(_store(tester).draft.dropoff, isNull);
    expect(find.text('Marché Arzèkè'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('adresses : erreur de détails affichée sans confirmer le lieu', (tester) async {
    _useAutocomplete().failDetails = true;
    await _open(tester, R.cTrajet);
    await _tap(tester, 'Choisir sur la carte');
    await tester.enterText(find.byType(TextField).last, 'marché');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    await tester.tap(find.text('Marché Arzèkè'));
    await tester.pump();
    expect(find.text('Impossible de récupérer cette adresse. Réessaie.'), findsOneWidget);
    expect(_store(tester).draft.dropoff, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('inscription chargeur : numéro et code contrôlés, puis identité exigée', (tester) async {
    final server = FakeServer()
      ..on('POST', 'auth/phone/verify', (r, m) => {'phone': '+2290190112233', 'accountExists': false, 'phoneVerificationToken': 'pv-token'});
    await _open(tester, R.compte, server: server, signIn: false);
    await _tap(tester, 'Compte chargeur');

    // Numéro vide, puis trop court : message d'erreur, pas de passage à la suite.
    await _tap(tester, 'Recevoir le code');
    expect(find.text('Indique un numéro de téléphone.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '0197');
    await _tap(tester, 'Recevoir le code');
    expect(find.text('Le numéro doit compter 10 chiffres.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '0190112233');
    await _tap(tester, 'Recevoir le code');
    expect(find.text('Le code reçu par SMS'), findsOneWidget);

    await _tap(tester, 'Vérifier');
    expect(find.text('Saisis les 6 chiffres du code.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '482159');
    await _tap(tester, 'Vérifier');
    expect(find.text('Comment t’appelles-tu ?'), findsOneWidget);

    await _tap(tester, 'Créer mon compte');
    expect(find.text('Indique ton prénom.'), findsOneWidget);
    expect(find.text('Indique ton nom.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0), 'Awa');
    await tester.enterText(find.byType(TextFormField).at(1), 'Zinsou');
    await tester.enterText(find.byType(TextFormField).at(3), 'awa@');
    await _tap(tester, 'Créer mon compte');
    expect(find.text('Cette adresse e-mail n’est pas valide.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(3), 'awa@exemple.bj');
    await _tap(tester, 'Créer mon compte');
    expect(find.text('Choisis un mot de passe.'), findsOneWidget);

    // Mot de passe trop court, puis confirmation différente.
    await tester.enterText(find.byType(TextFormField).at(4), 'court');
    await _tap(tester, 'Créer mon compte');
    expect(find.text('Le mot de passe doit compter au moins 8 caractères.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(4), 'motdepasse');
    await tester.enterText(find.byType(TextFormField).at(5), 'motdepasse2');
    await _tap(tester, 'Créer mon compte');
    expect(find.text('Les deux mots de passe ne sont pas identiques.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('adresse : nom et emplacement obligatoires', (tester) async {
    await _open(tester, R.cAdresses);
    await _tap(tester, 'Ajouter une adresse');
    await _tap(tester, 'Enregistrer');
    expect(find.text('Donne un nom à cette adresse.'), findsOneWidget);
    expect(find.text('Place l’adresse sur la carte.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('profil : nom obligatoire', (tester) async {
    await _open(tester, R.infos, args: Role.chargeur);
    await tester.enterText(find.byType(TextFormField).first, '');
    await _tap(tester, 'Enregistrer');
    expect(find.text('Indique ton prénom et ton nom.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('connexion : champs obligatoires, puis accès au compte', (tester) async {
    await _open(tester, R.compte, signIn: false);
    await _tap(tester, 'Me connecter');
    expect(find.text('Content de te revoir'), findsOneWidget);
    await _tap(tester, 'Me connecter');
    expect(find.text('Indique un numéro de téléphone.'), findsOneWidget);
    expect(find.text('Saisis ton mot de passe.'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), '0197000012');
    await tester.enterText(find.byType(TextFormField).at(1), 'motdepasse');
    await _tap(tester, 'Me connecter');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await _wait(tester);
    expect(find.text('Bonjour, Awa'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('aide : la réponse se déplie et la recherche filtre', (tester) async {
    await _open(tester, R.cAide);
    await _tap(tester, 'Quand dois-je payer le solde ?');
    expect(find.textContaining('avant le déchargement'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'annule');
    await _wait(tester, 600);
    expect(find.text('Que se passe-t-il si j’annule ?'), findsOneWidget);
    expect(find.text('Comment le prix est-il calculé ?'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
