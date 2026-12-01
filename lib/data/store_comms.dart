part of 'store.dart';

// Commun aux deux rôles, mode serveur (lot 4 et suite) : messagerie (assistance et chat de
// mission), notifications et push (jeton FCM, ouverture au toucher), signalements, documents légaux.
// Rempli par l'agent transversal (branche `mob/comms`).

/// Conversations, notifications et signalements venus du serveur.
class CommsState {
  /// Oublie tout (déconnexion).
  void clear() {}
}

extension StoreComms on AppStore {
  /// Recharge messagerie et notifications (appelé par `refresh`).
  Future<void> _refreshComms() async {}

  /// Abonnements au temps réel commun (`chat:message`, `chat:read`).
  List<StreamSubscription<Object?>> _commsListeners(Realtime rt) => const [];

  /// Juste avant la déconnexion, tant que la session est valide (ex. oublier le jeton push).
  Future<void> _commsSignOut() async {}
}
