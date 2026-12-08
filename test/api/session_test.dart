// Reprise de la session au lancement : seule une session refusée par le serveur est effacée ;
// panne du serveur ou réseau absent la gardent. Session expirée : le jeton push est supprimé.
import 'package:flutter_test/flutter_test.dart';
import 'package:ifret/api/backend.dart';
import 'package:ifret/data/store.dart';
import 'package:ifret/routes.dart';
import 'package:ifret/services/push.dart';

import 'fake_server.dart';
import '../support/fakes.dart';

Future<(AppStore, MemoryTokenStore)> _launch(FakeServer server, {PushService? push}) async {
  final tokens = MemoryTokenStore()..tokens = const Tokens('a1', 'r1');
  final store = AppStore(api: server.backend(tokens: tokens))..comms.push = push;
  return (store, tokens);
}

void main() {
  test('serveur en panne sur /me : pas d’entrée, mais la session est gardée', () async {
    final server = FakeServer(profile: 'SHIPPER')..on('GET', 'me', (r, m) => const FakeError(503, 'SERVICE_UNAVAILABLE'));
    final (store, tokens) = await _launch(server);
    expect(await store.restoreSession(), isNull);
    expect(tokens.tokens, isNotNull);
  });

  test('liste des courses en panne : on entre quand même, session gardée', () async {
    final server = FakeServer(profile: 'SHIPPER')..on('GET', 'missions', (r, m) => const FakeError(500, 'INTERNAL_ERROR'));
    final (store, tokens) = await _launch(server);
    expect(await store.restoreSession(), R.c);
    expect(tokens.tokens, isNotNull);
  });

  test('autre chargement en panne : on entre quand même', () async {
    final server = FakeServer(profile: 'SHIPPER')..on('GET', 'me/notifications', (r, m) => const FakeError(502, 'BAD_GATEWAY'));
    final (store, tokens) = await _launch(server);
    expect(await store.restoreSession(), R.c);
    expect(tokens.tokens, isNotNull);
  });

  test('jeton expiré, renouvellement en panne : session gardée', () async {
    final server = FakeServer(profile: 'SHIPPER')
      ..on('GET', 'me', (r, m) => const FakeError(401, 'TOKEN_EXPIRED'))
      ..on('POST', 'auth/refresh', (r, m) => const FakeError(503, 'SERVICE_UNAVAILABLE'));
    final (store, tokens) = await _launch(server);
    var signedOut = false;
    store.onSignedOut = () => signedOut = true;
    expect(await store.restoreSession(), isNull);
    expect(tokens.tokens, isNotNull);
    expect(signedOut, isFalse);
  });

  test('renouvellement refusé : session effacée, jeton push supprimé sans appeler le serveur', () async {
    final server = FakeServer(profile: 'SHIPPER')
      ..on('GET', 'me', (r, m) => const FakeError(401, 'TOKEN_EXPIRED'))
      ..on('POST', 'auth/refresh', (r, m) => const FakeError(401, 'REFRESH_TOKEN_REUSED'));
    final push = FakePush();
    final (store, tokens) = await _launch(server, push: push);
    var signedOut = false;
    store.onSignedOut = () => signedOut = true;
    expect(await store.restoreSession(), isNull);
    expect(tokens.tokens, isNull);
    expect(signedOut, isTrue);
    expect(push.deletes, 1);
    expect(server.calls.where((c) => c.startsWith('DELETE me/devices')), isEmpty);
  });

  test('compte suspendu (403) : session effacée', () async {
    final server = FakeServer(profile: 'SHIPPER')..on('GET', 'me', (r, m) => const FakeError(403, 'ACCOUNT_SUSPENDED'));
    final (store, tokens) = await _launch(server);
    expect(await store.restoreSession(), isNull);
    expect(tokens.tokens, isNull);
  });
}
