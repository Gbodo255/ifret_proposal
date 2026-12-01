// Connexion temps réel : jeton refusé (UNAUTHENTICATED) puis renouvelé, réseau absent, session
// perdue, et renouvellement du jeton pendant une connexion ouverte. Faux socket, faux serveur.
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ifret/api/backend.dart';
import 'package:ifret/api/realtime.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

class _FakeSocket extends Fake implements io.Socket {
  bool isConnected = false;
  int connects = 0, disconnects = 0;
  bool disposed = false;

  @override
  bool get connected => isConnected;

  @override
  io.Socket connect() {
    connects++;
    isConnected = true;
    return this;
  }

  @override
  io.Socket disconnect() {
    disconnects++;
    isConnected = false;
    return this;
  }

  @override
  void clearListeners() {}

  @override
  void dispose() => disposed = true;
}

/// Réponse de `POST auth/refresh` : nulle = réseau coupé.
typedef _Refresh = http.Response? Function();

Future<(ApiClient, SocketRealtime, _FakeSocket)> _setUp(_Refresh Function() refresh) async {
  final client = ApiClient(
    baseUrl: 'http://api.test',
    tokenStore: MemoryTokenStore(),
    httpClient: MockClient((r) async {
      final response = refresh()();
      if (response == null) throw http.ClientException('hors ligne');
      return response;
    }),
  );
  await client.saveTokens(const Tokens('a1', 'r1'));
  final socket = _FakeSocket();
  final rt = SocketRealtime(client, openSocket: () => socket);
  rt.connect();
  return (client, rt, socket);
}

http.Response _tokens(String access) => http.Response('{"data":{"accessToken":"$access","refreshToken":"r2"}}', 200, headers: {'content-type': 'application/json'});

void main() {
  setUp(() => SocketRealtime.refreshBackoff = const [Duration(milliseconds: 10), Duration(milliseconds: 20)]);

  test('jeton refusé sans réseau : le temps réel reste voulu et réessaie jusqu’au retour du réseau', () async {
    var online = false;
    final (client, rt, socket) = await _setUp(() => () => online ? _tokens('a2') : null);
    expect(socket.connects, 1);
    socket.isConnected = false; // le serveur coupe après UNAUTHENTICATED

    await rt.recoverAuth();
    expect(rt.wanted, isTrue);
    expect(client.signedIn, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(rt.wanted, isTrue, reason: 'nouveaux essais, sans abandon');

    online = true;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(client.accessToken, 'a2');
    expect(socket.connected, isTrue);
    expect(socket.connects, 2);
    rt.dispose();
  });

  test('jeton refusé et session perdue : déconnexion', () async {
    final (client, rt, socket) = await _setUp(() => () => http.Response('{"error":{"code":"TOKEN_EXPIRED","message":"x"}}', 401, headers: {'content-type': 'application/json'}));
    await rt.recoverAuth();
    expect(client.signedIn, isFalse);
    expect(rt.wanted, isFalse);
    expect(socket.disposed, isTrue);
    rt.dispose();
  });

  test('jeton renouvelé pendant une connexion ouverte : pas de coupure', () async {
    final (client, rt, socket) = await _setUp(() => () => _tokens('a2'));
    expect(socket.connected, isTrue);
    await client.refreshSession();
    expect(client.accessToken, 'a2');
    expect(socket.disconnects, 0);
    expect(socket.connects, 1);

    // Coupé entre-temps : le nouveau jeton rouvre la connexion.
    socket.isConnected = false;
    await client.refreshSession();
    expect(socket.connects, 2);
    rt.dispose();
  });
}
