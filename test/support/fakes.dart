// Doublures des tests : temps réel, push et vérification du numéro, sans réseau ni Firebase.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:ifret/api/dto.dart';
import 'package:ifret/api/phone_auth.dart';
import 'package:ifret/api/realtime.dart';
import 'package:ifret/services/push.dart';

/// Temps réel des tests : rien ne part sur le réseau, les événements sont émis à la demande.
class FakeRealtime extends Realtime {
  bool _connected = false;
  int connects = 0;

  /// Positions envoyées par l'app.
  final sentLocations = <LocationPoint>[];

  /// Réponse à chaque position envoyée.
  LocationAck locationAck = const LocationAck(true);

  @override
  bool get connected => _connected;

  @override
  void connect() {
    if (_connected) return;
    _connected = true;
    connects++;
    setConnected(true);
  }

  @override
  void disconnect() {
    if (!_connected) return;
    _connected = false;
    setConnected(false);
  }

  @override
  Future<LocationAck> emitLocation(LocationPoint point) async {
    if (!_connected) return const LocationAck(false, 'DISCONNECTED');
    sentLocations.add(point);
    return locationAck;
  }

  /// Simule un événement du serveur.
  void emit(String event, Json payload) => deliver(event, payload);
}

/// Push des tests : rien ne part, les notifications sont simulées à la demande.
class FakePush implements PushService {
  FakePush({this.token = 'fake-fcm-token-0001', this.granted = true});

  String? token;
  bool granted;
  int permissionRequests = 0;
  int deletes = 0;
  PushMessage? initial;

  final _refresh = StreamController<String>.broadcast();
  final _foreground = StreamController<PushMessage>.broadcast();
  final _opened = StreamController<PushMessage>.broadcast();

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return granted;
  }

  @override
  Future<String?> getToken() async => granted ? token : null;

  @override
  Future<void> deleteToken() async => deletes++;

  @override
  Stream<String> get onTokenRefresh => _refresh.stream;

  @override
  Stream<PushMessage> get onForeground => _foreground.stream;

  @override
  Stream<PushMessage> get onOpened => _opened.stream;

  @override
  Future<PushMessage?> initialMessage() async {
    final m = initial;
    initial = null;
    return m;
  }

  /// Firebase renouvelle le jeton.
  void refreshToken(String next) {
    token = next;
    _refresh.add(next);
  }

  /// Une notification arrive, app au premier plan.
  void receive(PushMessage m) => _foreground.add(m);

  /// Appui sur une notification, app en arrière-plan.
  void open(PushMessage m) => _opened.add(m);
}

/// Vérification du numéro des tests : aucun SMS, tout code passe et rend le jeton `test-phone:<numéro>`.
class FakePhoneAuth implements PhoneAuth {
  final _auto = ValueNotifier(false);

  @override
  ValueListenable<bool> get autoVerified => _auto;

  @override
  Future<void> sendCode(String phone, {bool resend = false}) async {}

  @override
  Future<String> confirm(String phone, String smsCode) async => 'test-phone:$phone';
}
