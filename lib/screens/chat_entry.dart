import 'package:flutter/material.dart';

import '../api/backend.dart' show ApiException;
import '../data/store.dart';
import '../routes.dart';
import '../services/push.dart';
import '../widgets/extras.dart';

// Points d'entrée de la messagerie pour les autres écrans (course du chargeur, mission du
// transporteur, aide, notifications, push) : ils ouvrent la bonne conversation sans connaître
// le serveur. En démonstration, ils ouvrent les conversations d'exemple.

/// Ouvre le chat de la course [missionId] (le crée au besoin), puis l'écran de conversation.
/// Avant qu'un transporteur accepte, le serveur refuse (409) : un message l'explique.
void openMissionChat(BuildContext context, String missionId) => _open(context, () => context.store.openMissionConversation(missionId), mission: true);

/// Ouvre la conversation avec l'assistance ILT.
void openSupportChat(BuildContext context) => _open(context, () => context.store.openSupportConversation());

Future<void> _open(BuildContext context, Future<String> Function() find, {bool mission = false}) async {
  final store = context.store;
  try {
    final id = await find();
    if (context.mounted) context.go(R.chat, args: id);
  } on ApiException catch (e) {
    if (!context.mounted) return;
    if (mission && e.status == 409) {
      toast(context, store.role == Role.chargeur ? 'Le chat sera disponible quand un transporteur aura accepté ta course.' : 'Le chat sera disponible une fois la mission acceptée.');
    } else {
      toast(context, e.userMessage);
    }
  }
}

/// Ouvre l'écran d'une notification : conversation, course, mission, offres, ou l'accueil du rôle.
/// [fromList] : ouverte depuis la liste des notifications (sinon depuis un push).
void openNotif(BuildContext context, Notif n, {bool fromList = true}) {
  if (n.route == R.chat && n.args is ChatTarget) {
    final missionId = (n.args! as ChatTarget).missionId;
    return missionId == null ? openSupportChat(context) : openMissionChat(context, missionId);
  }
  if (n.route == R.c || n.route == R.t) {
    final role = n.route == R.c ? Role.chargeur : Role.transporteur;
    final tab = n.args is int ? n.args! as int : 0;
    // Accueil sans onglet précis : depuis la liste, on la ferme ; depuis un push, on reste où l'on est.
    if (tab == 0) {
      if (fromList) Navigator.maybePop(context);
      return;
    }
    return context.home(role, tab: tab);
  }
  context.go(n.route, args: n.args);
}

/// Ouvre l'écran d'une notification push touchée par l'utilisateur.
void openPush(BuildContext context, PushMessage m) {
  final store = context.store;
  final target = notifTarget(store.role, m.event, m.missionId);
  if (m.notificationId != null) {
    final read = store.notifsOf(store.role).where((n) => n.id == m.notificationId).toList();
    if (read.isNotEmpty) store.markRead(store.role, read);
  }
  openNotif(context, Notif('', target.icon, m.title ?? '', m.body ?? '', '', target.route, args: target.args, event: m.event), fromList: false);
}
