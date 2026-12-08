// Messagerie, notifications, push et signalements en mode serveur, face au faux serveur
// et au faux temps réel : magasin d'abord, puis écrans.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ifret/api/backend.dart';
import 'package:ifret/api/realtime.dart';
import 'package:ifret/app.dart';
import 'package:ifret/data/store.dart';
import 'package:ifret/routes.dart';
import 'package:ifret/screens/chat_entry.dart';
import 'package:ifret/services/device.dart' show testPosition;
import 'package:ifret/services/push.dart';

import 'fake_server.dart';
import '../support/fakes.dart';
import '../support/places.dart';

String _at(int minutes) => DateTime.utc(2026, 12, 1, 9).add(Duration(minutes: minutes)).toIso8601String();

Map<String, Object?> _message(String id, int minute, {String sender = 'u2', String? body, String kind = 'TEXT', String type = 'USER', String conversation = 'c1'}) => {
      'id': id,
      'conversationId': conversation,
      'kind': kind,
      'senderType': type,
      'senderUserId': type == 'USER' ? sender : null,
      'senderName': sender == 'u1' ? 'Awa' : 'Rodrigue',
      'body': kind == 'PHOTO' ? null : (body ?? 'Message $id'),
      'photoUrl': null,
      'createdAt': _at(minute),
    };

Map<String, Object?> _conversation({String id = 'c1', String kind = 'MISSION', String? missionId = 'mi1', int unread = 0, Map<String, Object?>? last, String? closedAt}) => {
      'id': id,
      'kind': kind,
      'missionId': kind == 'MISSION' ? missionId : null,
      'lastMessage': last,
      'lastMessageAt': last?['createdAt'],
      'unreadCount': unread,
      'closedAt': closedAt,
      'createdAt': _at(0),
    };

Map<String, Object?> _notif(String id, String event, {String? missionId, bool read = false}) => {
      'id': id,
      'event': event,
      'title': 'Titre $id',
      'body': 'Texte $id',
      'missionId': missionId,
      'readAt': read ? _at(1) : null,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    };

/// Faux serveur avec une conversation de mission (c1) de 45 messages : 30 récents, puis 15 plus anciens.
FakeServer _server({String profile = 'SHIPPER', String? carrierStatus}) {
  final server = FakeServer(profile: profile, carrierStatus: carrierStatus);
  var sent = 0;
  server
    ..on('GET', 'conversations', (r, m) => [_conversation(unread: 2, last: _message('m45', 45))])
    ..on('POST', 'conversations/support', (r, m) => _conversation(id: 'sup', kind: 'SUPPORT'))
    ..on('POST', 'conversations/missions/mi1', (r, m) => _conversation(unread: 2, last: _message('m45', 45)))
    ..on('POST', 'conversations/missions/mi2', (r, m) => const FakeError(409, 'CONFLICT'))
    ..on('GET', r'conversations/(\w+)/messages', (r, m) {
      final before = r.url.queryParameters['before'];
      if (m.group(1) != 'c1') return const FakePage([], {'nextCursor': null});
      // Du plus récent au plus ancien, comme le serveur.
      final ids = before == null ? [for (var i = 45; i > 15; i--) i] : [for (var i = 15; i > 0; i--) i];
      return FakePage([for (final i in ids) _message('m$i', i, sender: i.isEven ? 'u1' : 'u2')], {'nextCursor': before == null ? 'm16' : null});
    })
    ..on('POST', r'conversations/(\w+)/messages', (r, m) {
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      sent++;
      return _message('s$sent', 100 + sent, sender: 'u1', conversation: m.group(1)!, kind: body['photoKey'] == null ? 'TEXT' : 'PHOTO', body: body['body'] as String?);
    })
    ..on('POST', r'conversations/\w+/read', (r, m) => null)
    ..on('POST', 'files/upload-url', (r, m) => {'key': 'files/k1.jpg', 'url': 'http://storage.test/bucket/k1.jpg', 'method': 'PUT', 'headers': {'content-type': 'image/jpeg'}})
    ..on('PUT', r'/bucket/.*', (r, m) => http.Response('', 200))
    ..on('POST', 'me/devices', (r, m) => null)
    ..on('DELETE', r'me/devices/.*', (r, m) => null)
    ..on('POST', 'reports', (r, m) {
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      return {'id': 'r1', 'reference': 'SIG-0112-0001', 'category': body['category'], 'description': body['description'], 'status': 'OPEN', 'photoUrls': [], 'location': body['location'], 'resolutionNote': null, 'createdAt': _at(5), 'resolvedAt': null};
    })
    ..on('GET', 'reports', (r, m) => FakePage([
          {'id': 'r0', 'reference': 'SIG-2811-0007', 'category': 'MAJOR_DELAY', 'description': 'Camion en retard de 3 h.', 'status': 'RESOLVED', 'photoUrls': [], 'location': null, 'resolutionNote': 'Geste commercial accordé.', 'createdAt': _at(0), 'resolvedAt': _at(60)},
        ], const {'page': 1, 'perPage': 50, 'total': 1, 'totalPages': 1}))
    ..on('GET', r'legal/(terms|privacy)/current', (r, m) => {'type': m.group(1)!.toUpperCase(), 'version': '2.1', 'publishedAt': _at(0), 'contentUrl': 'https://storage.test/legal/${m.group(1)}.html'});
  return server;
}

Future<AppStore> _signedIn(FakeServer server, {FakeRealtime? realtime, PushService? push}) async {
  final store = AppStore(api: server.backend(), realtime: realtime);
  store.comms.push = push;
  await store.login('0197000012', 'motdepasse');
  return store;
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  // Les signalements joignent la position de l'appareil.
  setUp(() => testPosition = TestPlaces.cotonou);
  tearDown(() => testPosition = null);

  group('messagerie', () {
    test('conversations, messages par pages, envoi texte et photo', () async {
      final server = _server();
      final store = await _signedIn(server, realtime: FakeRealtime());
      expect(store.comms.userId, 'u1');
      expect(store.comms.threads.single.unread, 2);
      expect(store.unreadMessages, 2);
      expect(store.threadName(store.comms.threads.single), 'Rodrigue');

      expect(await store.openMissionConversation('mi1'), 'c1');
      await store.loadMessages('c1');
      final t = store.comms.thread('c1')!;
      expect(t.messages, hasLength(30));
      expect(t.messages.first.id, 'm16', reason: 'du plus ancien au plus récent');
      expect(t.messages.last.id, 'm45');
      expect(t.hasOlder, isTrue);

      await store.loadMessages('c1', older: true);
      expect(server.requests.last.url.queryParameters['before'], 'm16');
      expect(t.messages, hasLength(45));
      expect(t.messages.first.id, 'm1');
      expect(t.hasOlder, isFalse);

      await store.readConversation('c1');
      expect(server.calls.last, 'POST conversations/c1/read');
      expect(t.unread, 0);

      await store.sendChatText('c1', '  Je suis au portail  ');
      expect(server.lastBody('POST', 'conversations/c1/messages'), {'body': 'Je suis au portail'});
      expect(t.messages.last.body, 'Je suis au portail');
      expect(t.pending, isEmpty);
      expect(store.messagePreview(t.last!), 'Toi : Je suis au portail');

      await store.sendChatPhoto('c1', kPhotoWithoutFile);
      expect(server.lastBody('POST', 'files/upload-url')!['purpose'], 'CHAT_PHOTO');
      expect(server.calls, contains('PUT /bucket/k1.jpg'));
      expect(server.lastBody('POST', 'conversations/c1/messages'), {'photoKey': 'files/k1.jpg'});
      expect(t.messages.last.kind, MessageKind.photo);
    });

    test('temps réel : message reçu, non-lu ou lu selon l’écran, accusé de lecture', () async {
      final server = _server();
      final rt = FakeRealtime();
      final store = await _signedIn(server, realtime: rt);
      await store.loadMessages('c1');
      final t = store.comms.thread('c1')!;

      // Conversation fermée à l'écran : le message compte comme non lu.
      rt.emit(RealtimeEvent.chatMessage, _message('m46', 46, body: 'Je passe Bohicon'));
      await _settle();
      expect(t.messages.last.id, 'm46');
      expect(t.unread, 3);

      // Le même message deux fois (réponse HTTP puis écho temps réel) ne s'affiche qu'une fois.
      rt.emit(RealtimeEvent.chatMessage, _message('m46', 46, body: 'Je passe Bohicon'));
      await _settle();
      expect(t.messages.where((m) => m.id == 'm46'), hasLength(1));

      // Conversation affichée : le message est lu aussitôt.
      store.comms.openConversation = 'c1';
      await store.readConversation('c1');
      rt.emit(RealtimeEvent.chatMessage, _message('m47', 47));
      await _settle();
      expect(t.unread, 0);
      expect(server.calls.where((c) => c == 'POST conversations/c1/read'), hasLength(2));

      // Les échos de mes deux lectures sont ignorés, puis l'autre partie lit.
      for (var i = 0; i < 2; i++) {
        rt.emit(RealtimeEvent.chatRead, {'conversationId': 'c1', 'reader': 'USER', 'readAt': _at(48)});
      }
      await _settle();
      expect(t.othersReadAt, isNull);
      rt.emit(RealtimeEvent.chatRead, {'conversationId': 'c1', 'reader': 'USER', 'readAt': _at(50)});
      await _settle();
      expect(t.othersReadAt, DateTime.parse(_at(50)).toLocal());

      // Message d'une conversation inconnue : la liste est rechargée.
      final before = server.calls.where((c) => c == 'GET conversations').length;
      rt.emit(RealtimeEvent.chatMessage, _message('x1', 49, conversation: 'c9'));
      await _settle();
      expect(server.calls.where((c) => c == 'GET conversations').length, before + 1);
    });

    test('chat de mission avant acceptation : 409', () async {
      final store = await _signedIn(_server());
      expect(() => store.openMissionConversation('mi2'), throwsA(isA<ApiException>().having((e) => e.status, 'status', 409)));
    });
  });

  group('notifications', () {
    test('chargeur : icône et écran par événement, compteur du serveur, tout marquer lu', () async {
      final server = _server()
        ..on('GET', 'me/notifications', (r, m) => FakePage([
              _notif('n1', 'mission.driver_found', missionId: 'mi1'),
              _notif('n2', 'chat.message', missionId: 'mi1'),
              _notif('n3', 'support.reply'),
              _notif('n4', 'campaign', read: true),
            ], const {'page': 1, 'perPage': 50, 'total': 12, 'totalPages': 1, 'unread': 9}));
      final store = await _signedIn(server);
      expect(server.requests.firstWhere((r) => r.url.path.endsWith('me/notifications')).url.queryParameters['perPage'], '50');
      final notifs = store.notifsOf(Role.chargeur);
      expect(notifs.map((n) => n.route), [R.cCourse, R.chat, R.chat, R.c]);
      expect(notifs[0].args, 'mi1');
      expect((notifs[1].args! as ChatTarget).missionId, 'mi1');
      expect((notifs[2].args! as ChatTarget).missionId, isNull);
      expect(notifs[0].event, 'mission.driver_found');
      expect(store.unreadNotifs(Role.chargeur), 9, reason: 'meta.unread, au-delà de la page chargée');

      await store.markRead(Role.chargeur, [notifs[0]]);
      expect(server.lastBody('POST', 'me/notifications/read'), {'ids': ['n1']});
      expect(store.unreadNotifs(Role.chargeur), 8);

      await store.markRead(Role.chargeur);
      expect(server.lastBody('POST', 'me/notifications/read'), <String, dynamic>{}, reason: 'sans ids : tout est lu');
      expect(store.unreadNotifs(Role.chargeur), 0);
    });

    test('transporteur : offres, mission, gains et dossier', () {
      expect(notifTarget(Role.transporteur, 'dispatch.new_mission', 'mi1').route, R.t);
      expect(notifTarget(Role.transporteur, 'mission.cancelled_by_shipper', 'mi1').route, R.t);
      expect(notifTarget(Role.transporteur, 'mission.cancelled_by_shipper', 'mi1').args, 0);
      expect(notifTarget(Role.transporteur, 'payout.paid', null).route, R.t);
      expect(notifTarget(Role.transporteur, 'payout.paid', null).args, 2);
      expect(notifTarget(Role.transporteur, 'verification.carrier.approved', null).route, R.tDossier);
      expect(notifTarget(Role.chargeur, 'mission.amount_owed', null).args, 1);
    });
  });

  group('push', () {
    test('jeton envoyé à la connexion, renouvelé, retiré à la déconnexion', () async {
      final server = _server();
      final push = FakePush();
      final store = await _signedIn(server, push: push);
      expect(push.permissionRequests, 1);
      expect(server.lastBody('POST', 'me/devices'), {'token': 'fake-fcm-token-0001', 'platform': 'ANDROID'});
      expect(store.comms.pushToken, 'fake-fcm-token-0001');

      // Un nouveau chargement (reconnexion) ne renvoie pas le jeton.
      await store.refresh();
      expect(server.calls.where((c) => c == 'POST me/devices'), hasLength(1));

      push.refreshToken('fake-fcm-token-0002');
      await _settle();
      await _settle();
      expect(server.lastBody('POST', 'me/devices')!['token'], 'fake-fcm-token-0002');
      expect(server.calls, contains('DELETE me/devices/fake-fcm-token-0001'));

      await store.signOut();
      expect(server.calls, contains('DELETE me/devices/fake-fcm-token-0002'));
      expect(server.calls.indexOf('DELETE me/devices/fake-fcm-token-0002'), lessThan(server.calls.lastIndexOf('POST auth/logout')), reason: 'avant la fin de la session');
      expect(push.deletes, 1);
    });

    test('réglage coupé : pas de jeton, puis retiré ; notification au premier plan', () async {
      final server = _server();
      final push = FakePush();
      final store = AppStore(api: server.backend())..comms.push = push;
      store.settings['push'] = false;
      await store.login('0197000012', 'motdepasse');
      expect(server.calls, isNot(contains('POST me/devices')));

      await store.setPushEnabled(true);
      expect(server.calls, contains('POST me/devices'));
      PushMessage? banner;
      store.comms.onForegroundPush = (m) => banner = m;
      final loads = server.calls.where((c) => c == 'GET me/notifications').length;
      push.receive(const PushMessage(title: 'Transporteur trouvé', body: 'Rodrigue arrive.', data: {'notificationId': 'n9', 'event': 'mission.driver_found', 'missionId': 'mi1'}));
      await _settle();
      expect(banner?.missionId, 'mi1');
      expect(server.calls.where((c) => c == 'GET me/notifications').length, loads + 1);

      await store.setPushEnabled(false);
      expect(server.calls.last, 'DELETE me/devices/fake-fcm-token-0001');
      expect(store.comms.pushToken, isNull);
    });
  });

  group('signalements', () {
    test('photos REPORT_PHOTO, position, profil du rôle, liste', () async {
      final server = _server();
      final store = await _signedIn(server);
      final report = await store.sendReport(Role.chargeur, category: 'GOODS_DAMAGED', description: ' Cartons mouillés ', photos: [kPhotoWithoutFile, kPhotoWithoutFile], location: const LatLng(6.36, 2.43));
      expect(report.reference, 'SIG-0112-0001');
      expect(server.calls.where((c) => c == 'POST files/upload-url'), hasLength(2));
      expect(server.lastBody('POST', 'files/upload-url')!['purpose'], 'REPORT_PHOTO');
      final body = server.lastBody('POST', 'reports')!;
      expect(body['category'], 'GOODS_DAMAGED');
      expect(body['description'], 'Cartons mouillés');
      expect(body['photoKeys'], ['files/k1.jpg', 'files/k1.jpg']);
      expect(body['location'], {'lat': 6.36, 'lng': 2.43});
      expect(server.requests.lastWhere((r) => r.url.path.endsWith('/reports')).headers['x-active-profile'], 'SHIPPER');

      await store.loadReports(Role.chargeur);
      expect(store.comms.reports.single.reference, 'SIG-2811-0007');
      expect(store.comms.reports.single.status, ReportStatus.resolved);
    });
  });

  group('écrans', () {
    setUpAll(() async {
      final loader = FontLoader('WorkSans');
      for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
        loader.addFont(File('assets/fonts/WorkSans-$weight.ttf').readAsBytes().then((b) => ByteData.sublistView(b)));
      }
      await loader.load();
    });

    Future<void> wait(WidgetTester tester, [int ms = 1600]) async {
      for (var t = 0; t < ms; t += 200) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    /// L'app connectée au faux serveur, sur l'accueil du chargeur.
    Future<(AppStore, NavigatorState)> open(WidgetTester tester, FakeServer server, {FakeRealtime? realtime, FakePush? push}) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(IfretApp(backend: server.backend(), realtime: realtime ?? FakeRealtime(), push: push));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      final store = tester.element(find.byType(Navigator)).store;
      await tester.runAsync(() => store.login('0197000012', 'motdepasse'));
      navigator.pushNamedAndRemoveUntil(R.c, (_) => false);
      await wait(tester, 1000);
      return (store, navigator);
    }

    testWidgets('chat : messages du serveur, envoi, réception en direct, messages précédents', (tester) async {
      final server = _server();
      final rt = FakeRealtime();
      final (store, navigator) = await open(tester, server, realtime: rt);
      navigator.pushNamed(R.chat, arguments: 'c1');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await wait(tester);
      expect(find.text('Rodrigue'), findsOneWidget);
      expect(find.text('Message m45'), findsOneWidget);
      expect(store.comms.openConversation, 'c1');
      expect(server.calls, contains('POST conversations/c1/read'));

      await tester.enterText(find.byType(TextField), 'Le quai est libre');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await wait(tester, 400);
      expect(find.text('Le quai est libre'), findsOneWidget);

      rt.emit(RealtimeEvent.chatMessage, _message('m46', 46, body: 'J’arrive dans 5 minutes'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await wait(tester, 400);
      expect(find.text('J’arrive dans 5 minutes'), findsOneWidget);
      expect(store.comms.thread('c1')!.unread, 0, reason: 'conversation affichée : lue aussitôt');

      // Remonter en haut de la conversation charge les messages plus anciens.
      await tester.ensureVisible(find.text('Messages précédents'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await wait(tester, 400);
      expect(store.comms.thread('c1')!.messages, hasLength(47));
      expect(find.text('Messages précédents'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('chat de mission pas encore ouvert, puis notification et push qui ouvrent la conversation', (tester) async {
      final server = _server()
        ..on('GET', 'me/notifications', (r, m) => FakePage([_notif('n2', 'chat.message', missionId: 'mi1')], const {'unread': 1}));
      final push = FakePush();
      final (store, navigator) = await open(tester, server, push: push);

      openMissionChat(navigator.context, 'mi2');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await wait(tester, 400);
      expect(find.text('Le chat sera disponible quand un transporteur aura accepté ta course.'), findsOneWidget);

      navigator.pushNamed(R.cNotifications);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await wait(tester);
      await tester.tap(find.text('Titre n2'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await wait(tester);
      expect(find.text('Message m45'), findsOneWidget);
      expect(server.lastBody('POST', 'me/notifications/read'), {'ids': ['n2']});

      navigator.pushNamedAndRemoveUntil(R.c, (_) => false);
      await wait(tester, 600);
      push.open(const PushMessage(data: {'notificationId': 'n3', 'event': 'support.reply'}));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await wait(tester);
      expect(find.text('Assistance ILT'), findsOneWidget);
      expect(server.calls, contains('POST conversations/support'));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('signalement envoyé avec sa référence, puis la liste de mes signalements', (tester) async {
      final server = _server();
      final (_, navigator) = await open(tester, server);
      navigator.pushNamed(R.cSignalement);
      await wait(tester);
      await tester.enterText(find.byType(TextFormField).first, 'Deux cartons mouillés à la livraison.');
      await tester.pump();
      await tester.ensureVisible(find.text('Envoyer à ILT'));
      await tester.tap(find.text('Envoyer à ILT'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await wait(tester);
      expect(find.textContaining('SIG-0112-0001'), findsOneWidget);
      final body = server.lastBody('POST', 'reports')!;
      expect(body['category'], 'MAJOR_DELAY', reason: 'catégorie choisie par défaut, dans l’ordre du serveur');
      expect(body['location'], isNotNull);

      navigator.pushNamed(R.cSignalements);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await wait(tester);
      expect(find.text('Résolu'), findsOneWidget);
      expect(find.textContaining('SIG-2811-0007'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
