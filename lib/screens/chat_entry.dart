import 'package:flutter/widgets.dart';

import '../data/store.dart';
import '../routes.dart';
import '../widgets/extras.dart';

/// Ouvre la conversation de la course [missionId] avec le transporteur.
// TODO(comms): remplacé par l'agent transversal (messagerie serveur, POST /conversations/missions/:id).
void openMissionChat(BuildContext context, String missionId) {
  final store = context.store;
  if (store.live) {
    toast(context, 'La messagerie de la course arrive bientôt.');
    return;
  }
  context.go(R.chat, args: 'rodrigue');
}
