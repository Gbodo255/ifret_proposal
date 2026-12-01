import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// Notification push reçue : titre et texte affichés, données `{notificationId, event, missionId?}`.
class PushMessage {
  const PushMessage({this.title, this.body, this.data = const {}});
  final String? title;
  final String? body;
  final Map<String, String> data;

  String? get notificationId => data['notificationId'];

  /// Clé de l'événement (`mission.driver_found`, `chat.message`…).
  String get event => data['event'] ?? '';
  String? get missionId => data['missionId'];

  factory PushMessage.fromRemote(RemoteMessage m) => PushMessage(
        title: m.notification?.title,
        body: m.notification?.body,
        data: {for (final e in m.data.entries) e.key: '${e.value}'},
      );
}

/// Notifications push de l'appareil. Injectable : [FirebasePush] sur téléphone, [FakePush] en test.
abstract class PushService {
  /// Demande l'autorisation d'afficher des notifications. Vrai si elle est accordée.
  Future<bool> requestPermission();

  /// Jeton de l'appareil, nul s'il n'y en a pas (refus, pas de services Google).
  Future<String?> getToken();

  /// Oublie le jeton de l'appareil (déconnexion) : le prochain sera différent.
  Future<void> deleteToken();

  /// Nouveau jeton (renouvellement par Firebase).
  Stream<String> get onTokenRefresh;

  /// Notification reçue pendant que l'app est au premier plan (le système ne l'affiche pas).
  Stream<PushMessage> get onForeground;

  /// Appui sur une notification alors que l'app tournait en arrière-plan.
  Stream<PushMessage> get onOpened;

  /// Notification dont l'appui a lancé l'app, s'il y en a une (une seule fois).
  Future<PushMessage?> initialMessage();
}

/// Firebase Cloud Messaging. Firebase doit être initialisé (Android et iOS seulement).
///
/// On garde le jeton d'inscription FCM classique (`getToken`, `onTokenRefresh`), marqué obsolète
/// depuis firebase_messaging 17 au profit de l'identifiant d'installation (`register`,
/// `onRegistered`) : le serveur envoie ses push avec `sendEachForMulticast` sur des jetons
/// d'inscription (`POST /me/devices {token}`), pas encore sur des identifiants d'installation.
// ignore_for_file: deprecated_member_use
class FirebasePush implements PushService {
  FirebaseMessaging get _fcm => FirebaseMessaging.instance;

  @override
  Future<bool> requestPermission() async {
    final settings = await _fcm.requestPermission();
    // iOS : au premier plan, c'est l'app qui affiche la bannière, pas le système.
    if (defaultTargetPlatform == TargetPlatform.iOS) await _fcm.setForegroundNotificationPresentationOptions();
    return settings.authorizationStatus == AuthorizationStatus.authorized || settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String?> getToken() async {
    try {
      return await _fcm.getToken();
    } catch (_) {
      // Pas de services Google, APNs non configuré, réseau absent : pas de push, l'app marche quand même.
      return null;
    }
  }

  @override
  Future<void> deleteToken() async {
    try {
      await _fcm.deleteToken();
    } catch (_) {}
  }

  @override
  Stream<String> get onTokenRefresh => _fcm.onTokenRefresh;

  @override
  Stream<PushMessage> get onForeground => FirebaseMessaging.onMessage.map(PushMessage.fromRemote);

  @override
  Stream<PushMessage> get onOpened => FirebaseMessaging.onMessageOpenedApp.map(PushMessage.fromRemote);

  @override
  Future<PushMessage?> initialMessage() async {
    final m = await _fcm.getInitialMessage();
    return m == null ? null : PushMessage.fromRemote(m);
  }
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
