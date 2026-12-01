import 'package:flutter/widgets.dart';

import '../data/store.dart';
import '../routes.dart';
import '../widgets/extras.dart';

/// Ouvre le chat de la mission [missionId] (chargeur ou transporteur).
///
/// TODO(agent transversal) : brancher sur `POST /conversations/missions/:id` (ou le
/// `conversationId` de la mission côté transporteur). En attendant, ouvre l'ancien chat.
void openMissionChat(BuildContext context, String missionId) {
  final store = context.store;
  if (store.conversations.isEmpty) {
    toast(context, 'La messagerie de la mission arrive bientôt.');
    return;
  }
  context.go(R.chat);
}
