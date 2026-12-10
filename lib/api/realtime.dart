import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:socket_io_client/socket_io_client.dart' as io;

import 'client.dart';
import 'http_log.dart';
import 'dto.dart';

/// Noms des événements temps réel (`realtime-events.ts` du serveur).
abstract final class RealtimeEvent {
  static const driverLocation = 'driver:location';
  static const dispatchRequest = 'dispatch:request';
  static const dispatchWithdrawn = 'dispatch:withdrawn';
  static const missionStatus = 'mission:status';
  static const missionLocation = 'mission:location';
  static const missionAdjustment = 'mission:adjustment';
  static const paymentStatus = 'payment:status';
  static const carrierBalance = 'carrier:balance';
  static const chatMessage = 'chat:message';
  static const chatRead = 'chat:read';

  static const all = [dispatchRequest, dispatchWithdrawn, missionStatus, missionLocation, missionAdjustment, paymentStatus, carrierBalance, chatMessage, chatRead];
}

/// Événements poussés par le serveur pendant la session (Socket.IO, espace `/app`).
///
/// Chaque flux est typé ; s'abonner avant [connect] est permis. Les écrans ne se fient pas
/// qu'au temps réel : après une reconnexion ([connectedChanges] à vrai), ils rechargent ce
/// qu'ils affichent, car des événements ont pu être manqués.
abstract class Realtime {
  final _raw = StreamController<({String event, Json payload})>.broadcast();
  final _connections = StreamController<bool>.broadcast();

  /// Tous les événements reçus, avant lecture.
  Stream<({String event, Json payload})> get raw => _raw.stream;

  Stream<T> _on<T>(String event, T Function(Json) parse) => raw.where((e) => e.event == event).map((e) => parse(e.payload));

  Stream<MissionStatusEvent> get missionStatus => _on(RealtimeEvent.missionStatus, MissionStatusEvent.fromJson);
  Stream<MissionLocationEvent> get missionLocation => _on(RealtimeEvent.missionLocation, MissionLocationEvent.fromJson);
  Stream<MissionAdjustmentEvent> get missionAdjustment => _on(RealtimeEvent.missionAdjustment, MissionAdjustmentEvent.fromJson);
  Stream<PaymentStatusEvent> get paymentStatus => _on(RealtimeEvent.paymentStatus, PaymentStatusEvent.fromJson);
  Stream<AvailableMissionDto> get dispatchRequest => _on(RealtimeEvent.dispatchRequest, AvailableMissionDto.fromJson);
  Stream<DispatchWithdrawnEvent> get dispatchWithdrawn => _on(RealtimeEvent.dispatchWithdrawn, DispatchWithdrawnEvent.fromJson);
  Stream<CarrierBalanceEvent> get carrierBalance => _on(RealtimeEvent.carrierBalance, CarrierBalanceEvent.fromJson);
  Stream<MessageDto> get chatMessage => _on(RealtimeEvent.chatMessage, MessageDto.fromJson);
  Stream<ChatReadEvent> get chatRead => _on(RealtimeEvent.chatRead, ChatReadEvent.fromJson);

  /// Vrai à chaque connexion (ou reconnexion), faux à chaque coupure.
  Stream<bool> get connectedChanges => _connections.stream;

  bool get connected;

  /// Ouvre la connexion avec le jeton de la session. Sans effet si déjà connecté.
  void connect();

  /// Ferme la connexion (déconnexion du compte).
  void disconnect();

  /// Envoie la position du camion. Hors connexion : `LocationAck(false, 'DISCONNECTED')`,
  /// l'appelant passe alors par `POST /driver/locations`.
  Future<LocationAck> emitLocation(LocationPoint point);

  /// Pour les implémentations : un événement arrive.
  void deliver(String event, Object? payload) {
    if (payload is Map && !_raw.isClosed) _raw.add((event: event, payload: Map<String, dynamic>.from(payload)));
  }

  /// Pour les implémentations : l'état de la connexion change.
  void setConnected(bool value) {
    if (!_connections.isClosed) _connections.add(value);
  }

  void dispose() {
    disconnect();
    _raw.close();
    _connections.close();
  }
}

/// Connexion Socket.IO au serveur : `<baseUrl>/app`, chemin `/socket.io`, `auth: {token}`.
///
/// Le serveur ne vérifie le jeton qu'à la connexion : un jeton renouvelé sert à la prochaine
/// (re)connexion, sans couper celle en cours. S'il refuse le jeton (`error` UNAUTHENTICATED), on
/// le renouvelle puis on se reconnecte ; sans réseau, on réessaie plus tard ; la session perdue,
/// on se déconnecte.
class SocketRealtime extends Realtime {
  SocketRealtime(this.client, {this.openSocket}) {
    client.tokenListeners.add(_onToken);
  }

  final ApiClient client;

  /// Fabrique du socket, remplacée par les tests.
  @visibleForTesting
  final io.Socket Function()? openSocket;
  io.Socket? _socket;
  bool _wanted = false;
  Timer? _retry;
  int _retries = 0;

  /// Délais entre deux essais de renouvellement du jeton quand le réseau manque ; le dernier se répète.
  @visibleForTesting
  static List<Duration> refreshBackoff = const [Duration(seconds: 2), Duration(seconds: 5), Duration(seconds: 15), Duration(seconds: 30), Duration(minutes: 1)];

  @override
  bool get connected => _socket?.connected ?? false;

  /// Vrai tant que la session veut le temps réel (entre [connect] et [disconnect]).
  bool get wanted => _wanted;

  @override
  void connect() {
    _wanted = true;
    if (client.accessToken == null) return;
    final socket = _socket ??= (openSocket ?? _open)();
    if (!socket.connected) socket.connect();
  }

  io.Socket _open() {
    final socket = io.io(
      '${client.baseUrl}/app',
      io.OptionBuilder()
          .setTransports(['websocket'])
          .setPath('/socket.io')
          .disableAutoConnect()
          .enableForceNew()
          .enableReconnection()
          .setReconnectionDelay(1000)
          .setReconnectionDelayMax(10000)
          // Lu à chaque (re)connexion : toujours le jeton le plus récent.
          .setAuthFn((callback) => callback({'token': client.accessToken ?? ''}))
          .build(),
    );
    final url = '${client.baseUrl}/app';
    HttpLog.write('[WS] connexion à $url');
    socket
      ..onConnect((_) {
        HttpLog.write('[WS] ✅ connecté · ${socket.id}');
        setConnected(true);
      })
      ..onDisconnect((reason) {
        HttpLog.write('[WS] déconnecté · $reason');
        setConnected(false);
      })
      ..onConnectError((data) => HttpLog.write('[WS] ✖ échec de connexion à $url', ['${data.runtimeType} : $data']))
      ..onReconnectAttempt((n) => HttpLog.write('[WS] nouvel essai de connexion n° $n'))
      ..on('error', (data) {
        HttpLog.write('[WS] ⛔ erreur du serveur', [HttpLog.body(data)]);
        if (data is Map && data['code'] == 'UNAUTHENTICATED') recoverAuth();
      });
    for (final event in RealtimeEvent.all) {
      socket.on(event, (data) {
        HttpLog.write('[WS] ← $event', [HttpLog.body(data)]);
        deliver(event, data);
      });
    }
    return socket;
  }

  /// Jeton refusé par le serveur, qui coupe la connexion : on le renouvelle, ce qui reconnecte
  /// ([_onToken]). Sans réseau, nouvel essai après un délai croissant et borné ([refreshBackoff]).
  /// Seule une session perdue (jetons effacés) arrête le temps réel.
  @visibleForTesting
  Future<void> recoverAuth() async {
    if (!_wanted) return;
    _retry?.cancel();
    _retry = null;
    if (await client.refreshSession()) {
      _retries = 0;
      return;
    }
    if (!client.signedIn) return disconnect();
    if (!_wanted) return;
    final delay = refreshBackoff[math.min(_retries, refreshBackoff.length - 1)];
    _retries++;
    _retry = Timer(delay, recoverAuth);
  }

  void _onToken(String? token) {
    if (token == null) return disconnect();
    if (!_wanted) return;
    final socket = _socket;
    if (socket == null) return connect();
    // Connecté : le jeton n'est vérifié qu'à la connexion, le nouveau servira à la prochaine.
    if (!socket.connected) socket.connect();
  }

  @override
  void disconnect() {
    _wanted = false;
    _retry?.cancel();
    _retry = null;
    _retries = 0;
    final socket = _socket;
    _socket = null;
    socket
      ?..clearListeners()
      ..dispose();
    setConnected(false);
  }

  @override
  Future<LocationAck> emitLocation(LocationPoint point) {
    final socket = _socket;
    if (socket == null || !socket.connected) {
      HttpLog.write('[WS] → ${RealtimeEvent.driverLocation} non envoyé : déconnecté');
      return Future.value(const LocationAck(false, 'DISCONNECTED'));
    }
    final done = Completer<LocationAck>();
    final payload = point.toJson();
    HttpLog.write('[WS] → ${RealtimeEvent.driverLocation}', [HttpLog.body(payload)]);
    socket.emitWithAck(RealtimeEvent.driverLocation, payload, ack: (dynamic data) {
      HttpLog.write('[WS] ← accusé ${RealtimeEvent.driverLocation}', [HttpLog.body(data)]);
      if (!done.isCompleted) done.complete(data is Map ? LocationAck.fromJson(Map<String, dynamic>.from(data)) : const LocationAck(false, 'ERROR'));
    });
    return done.future.timeout(const Duration(seconds: 5), onTimeout: () {
      HttpLog.write('[WS] ✖ ${RealtimeEvent.driverLocation} : pas d’accusé en 5 s');
      return const LocationAck(false, 'DISCONNECTED');
    });
  }

  @override
  void dispose() {
    client.tokenListeners.remove(_onToken);
    super.dispose();
  }
}
