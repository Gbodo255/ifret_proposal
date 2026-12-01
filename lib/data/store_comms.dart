part of 'store.dart';

// Commun aux deux rôles, mode serveur (lot 4 et suite) : messagerie (assistance et chat de
// mission), notifications et push (jeton FCM, ouverture au toucher), signalements, documents légaux.
// En démonstration, la messagerie reste celle de [AppStore.conversations] et les signalements sont simulés.

/// Heure d'un message ou d'une notification : « 14:05 » le jour même, sinon « 9 nov. ».
String shortTime(DateTime d, [DateTime? now]) {
  final today = now ?? DateTime.now();
  return DateUtils.isSameDay(d, today) ? _hhmm(d) : '${d.day} ${_months[d.month - 1]}';
}

/// Conversation venue du serveur, avec ses messages chargés page par page.
class ChatThread {
  ChatThread(this.info) : unread = info.unreadCount, last = info.lastMessage, lastAt = info.lastMessageAt ?? info.lastMessage?.createdAt;

  ConversationDto info;
  String get id => info.id;
  bool get isSupport => info.kind == ConversationKind.support;

  /// Chat de mission fermé (48 h après la livraison) : lecture seule.
  bool get closed => !isSupport && info.closedAt != null;

  /// Messages chargés, du plus ancien au plus récent.
  final messages = <MessageDto>[];

  /// Messages en cours d'envoi, affichés à la suite.
  final pending = <PendingMessage>[];

  bool loaded = false;
  bool loadingOlder = false;

  /// Curseur des messages plus anciens ; nul : tout est chargé.
  String? olderCursor;
  bool get hasOlder => olderCursor != null;

  int unread;
  MessageDto? last;
  DateTime? lastAt;

  /// Prénom de l'autre personne (chat de mission), lu sur ses messages.
  String? otherName;

  /// Dernière lecture par l'autre partie (`chat:read`) : « Lu » sous mes messages plus anciens.
  DateTime? othersReadAt;

  void _add(MessageDto m) {
    if (messages.any((e) => e.id == m.id)) return;
    final at = messages.lastIndexWhere((e) => !e.createdAt.isAfter(m.createdAt));
    messages.insert(at + 1, m);
  }
}

/// Message parti de l'app, pas encore confirmé par le serveur.
class PendingMessage {
  PendingMessage(this.localId, {this.body, this.photoPath});
  final String localId;
  final String? body;
  final String? photoPath;
}

/// Cible d'une notification qui ouvre une conversation.
class ChatTarget {
  const ChatTarget.mission(String this.missionId);
  const ChatTarget.support() : missionId = null;
  final String? missionId;
}

/// Icône, écran et argument d'une notification du serveur, selon le rôle.
///
/// Chargeur : la course concernée (`R.cCourse`). Transporteur : les offres pour une nouvelle
/// mission, la mission sinon (`R.tMission`), les gains pour l'argent. Messages : la conversation
/// ([ChatTarget]). Sans écran précis : l'accueil du rôle ([R.c] ou [R.t], argument : onglet).
({IconData icon, String route, Object? args}) notifTarget(Role role, String event, String? missionId) {
  final shipper = role == Role.chargeur;
  final home = shipper ? R.c : R.t;
  final prefix = event.split('.').first;
  final icon = switch (prefix) {
    'chat' => LucideIcons.messageCircle,
    'support' => LucideIcons.headset,
    'dispatch' => LucideIcons.route,
    'mission' => event.contains('delivered') ? LucideIcons.packageCheck : (event.contains('found') || event.contains('accepted') ? LucideIcons.userCheck : LucideIcons.truck),
    'payment' || 'refund' || 'payout' || 'ledger' => LucideIcons.banknote,
    'adjustment' => LucideIcons.triangleAlert,
    'dispute' => LucideIcons.scale,
    'verification' => LucideIcons.badgeCheck,
    'document' => LucideIcons.fileText,
    'campaign' => LucideIcons.megaphone,
    'account' || 'carrier' || 'team' => LucideIcons.user,
    _ => LucideIcons.bell,
  };
  if (prefix == 'chat' && missionId != null) return (icon: icon, route: R.chat, args: ChatTarget.mission(missionId));
  if (prefix == 'support') return (icon: icon, route: R.chat, args: const ChatTarget.support());
  if (shipper) {
    if (missionId != null) return (icon: icon, route: R.cCourse, args: missionId);
    return (icon: icon, route: home, args: event == 'mission.amount_owed' ? 1 : 0);
  }
  if (prefix == 'dispatch') return (icon: icon, route: R.tOffres, args: missionId);
  if (prefix == 'payout' || prefix == 'ledger') return (icon: icon, route: home, args: 2);
  if (prefix == 'verification' || prefix == 'document') return (icon: icon, route: R.tDossier, args: true);
  if (missionId != null) return (icon: icon, route: R.tMission, args: missionId);
  return (icon: icon, route: home, args: 0);
}

/// Conversations, notifications et signalements venus du serveur.
class CommsState {
  /// Conversations du compte (mode serveur).
  final threads = <ChatThread>[];
  ChatThread? thread(String? id) => threads.where((t) => t.id == id).firstOrNull;
  bool conversationsLoaded = false;

  /// Utilisateur connecté : distingue mes messages de ceux des autres.
  String? userId;

  /// Conversation affichée à l'écran : ses nouveaux messages sont lus aussitôt.
  String? openConversation;

  /// Nombre de notifications non lues selon le serveur (`meta.unread`).
  int? unreadNotifications;

  /// Mes signalements, du plus récent au plus ancien.
  final reports = <ReportDto>[];
  bool reportsLoaded = false;

  /// Notifications push de l'appareil ; nul en démonstration et en test (sauf faux push injecté).
  PushService? push;

  /// Jeton envoyé au serveur pour ce compte, à retirer à la déconnexion.
  String? pushToken;

  /// Pour l'app : une notification arrive au premier plan (bannière) ; un appui doit ouvrir son écran.
  void Function(PushMessage message)? onForegroundPush;
  void Function(PushMessage message)? onOpenPush;

  /// Notification qui a lancé l'app, à ouvrir une fois l'accueil affiché.
  PushMessage? pendingOpen;

  final _pushSubscriptions = <StreamSubscription<Object?>>[];

  /// La notification de lancement n'est cherchée qu'une fois par lancement de l'app.
  var _initialChecked = false;

  /// Lectures faites par moi, dont l'écho `chat:read` ne dit rien de l'autre partie.
  final _selfReads = <String, int>{};
  var _localIds = 0;

  /// Oublie tout (déconnexion). Le service push et ses abonnements restent (propres à l'appareil).
  void clear() {
    threads.clear();
    conversationsLoaded = false;
    userId = null;
    openConversation = null;
    unreadNotifications = null;
    reports.clear();
    reportsLoaded = false;
    pushToken = null;
    pendingOpen = null;
    _selfReads.clear();
  }
}

extension StoreComms on AppStore {
  // ───────────── Messagerie ─────────────

  /// Messages non lus, toutes conversations confondues (badge de l'onglet Messages).
  int get unreadMessages => live ? comms.threads.fold(0, (sum, t) => sum + t.unread) : conversations.fold(0, (sum, c) => sum + c.unread);

  /// Conversations du serveur, la plus récente d'abord.
  List<ChatThread> get chatThreads => [...comms.threads]..sort((a, b) => (b.lastAt ?? b.info.createdAt).compareTo(a.lastAt ?? a.info.createdAt));

  /// Nom affiché d'une conversation du serveur.
  String threadName(ChatThread t) {
    if (t.isSupport) return 'Assistance ILT';
    if (t.otherName != null && t.otherName!.isNotEmpty) return t.otherName!;
    final course = courses.where((c) => c.id != null && c.id == t.info.missionId).firstOrNull;
    if (course != null && course.carrier.isNotEmpty && role == Role.chargeur) return course.carrier;
    return role == Role.chargeur ? 'Transporteur' : 'Chargeur';
  }

  /// Sous-titre d'une conversation du serveur : service, ou course concernée.
  String threadSubtitle(ChatThread t) {
    if (t.isSupport) return role == Role.chargeur ? 'Service client' : 'Service transporteurs';
    final course = courses.where((c) => c.id != null && c.id == t.info.missionId).firstOrNull;
    final what = course != null && course.ref.isNotEmpty ? '${course.ref} · ${course.route}' : (role == Role.chargeur ? 'Course' : 'Mission');
    return t.closed ? '$what · terminée' : what;
  }

  /// Aperçu d'un message dans la liste.
  String messagePreview(MessageDto m) => switch (m.kind) {
        MessageKind.photo => m.isMine(comms.userId) ? 'Tu as envoyé une photo' : 'Photo',
        _ => (m.isMine(comms.userId) ? 'Toi : ' : '') + (m.body ?? ''),
      };

  Future<void> loadConversations() async {
    if (!live) return;
    final items = await _api.conversations();
    update(() {
      final known = {for (final t in comms.threads) t.id: t};
      final open = comms.thread(comms.openConversation);
      comms.threads
        ..clear()
        ..addAll([
          for (final c in items)
            if (known[c.id] case final t?) (t..info = c..unread = c.unreadCount..last = c.lastMessage ?? t.last..lastAt = c.lastMessageAt ?? t.lastAt) else ChatThread(c),
          // La conversation affichée reste, même si la liste ne la contient pas encore.
          if (open != null && !items.any((c) => c.id == open.id)) open,
        ]);
      for (final t in comms.threads) {
        final m = t.last;
        if (!t.isSupport && m != null && !m.isMine(comms.userId) && m.senderType == 'USER') t.otherName ??= m.senderName;
      }
      comms.conversationsLoaded = true;
    });
  }

  ChatThread _keep(ConversationDto c) {
    final existing = comms.thread(c.id);
    if (existing != null) return existing..info = c;
    final t = ChatThread(c);
    update(() => comms.threads.add(t));
    return t;
  }

  /// Ouvre la conversation avec l'assistance ILT et rend son identifiant.
  Future<String> openSupportConversation() async {
    if (!live) return role == Role.chargeur ? 'ilt' : 'ilt-t';
    return _keep(await _api.openSupportConversation()).id;
  }

  /// Ouvre le chat d'une course et rend son identifiant. 409 CONFLICT avant l'acceptation.
  Future<String> openMissionConversation(String missionId) async {
    if (!live) return role == Role.chargeur ? 'rodrigue' : 'koffi';
    final known = comms.threads.where((t) => t.info.missionId == missionId).firstOrNull;
    if (known != null) return known.id;
    return _keep(await _api.openMissionConversation(missionId)).id;
  }

  /// Charge les derniers messages, ou ([older]) la page d'avant.
  Future<void> loadMessages(String conversationId, {bool older = false}) async {
    final t = comms.thread(conversationId);
    if (!live || t == null) return;
    if (older && (!t.hasOlder || t.loadingOlder)) return;
    if (older) update(() => t.loadingOlder = true);
    try {
      final page = await _api.messages(conversationId, before: older ? t.olderCursor : null);
      update(() {
        if (!older) t.messages.clear();
        for (final m in page.items) {
          t._add(m);
          if (!t.isSupport && !m.isMine(comms.userId) && m.senderType == 'USER') t.otherName ??= m.senderName;
        }
        t
          ..olderCursor = page.nextCursor
          ..loaded = true;
        if (!older && t.messages.isNotEmpty) {
          t
            ..last = t.messages.last
            ..lastAt = t.messages.last.createdAt;
        }
      });
    } finally {
      if (older) update(() => t.loadingOlder = false);
    }
  }

  /// Marque la conversation lue, ici et sur le serveur.
  Future<void> readConversation(String conversationId) async {
    final t = comms.thread(conversationId);
    if (!live || t == null) return;
    if (t.unread > 0) update(() => t.unread = 0);
    comms._selfReads.update(conversationId, (n) => n + 1, ifAbsent: () => 1);
    try {
      await _api.markConversationRead(conversationId);
    } on ApiException {
      comms._selfReads.update(conversationId, (n) => n > 0 ? n - 1 : 0);
    }
  }

  /// Envoie un texte. Le message s'affiche tout de suite, en attente de la confirmation.
  Future<void> sendChatText(String conversationId, String text) => _sendChat(conversationId, body: text.trim());

  /// Envoie une photo ([path] : fichier choisi, ou `demo`), déposée avec CHAT_PHOTO.
  Future<void> sendChatPhoto(String conversationId, String path) => _sendChat(conversationId, photoPath: path);

  Future<void> _sendChat(String conversationId, {String? body, String? photoPath}) async {
    final t = comms.thread(conversationId);
    if (t == null) return;
    final pending = PendingMessage('local-${comms._localIds++}', body: body, photoPath: photoPath);
    update(() => t.pending.add(pending));
    try {
      String? key;
      if (photoPath != null) {
        final (bytes, mime) = await _photoBytes(photoPath);
        key = await _api.uploadFile(FilePurpose.chatPhoto, bytes, mime);
      }
      final sent = await _api.sendMessage(conversationId, body: photoPath == null ? body : null, photoKey: key);
      update(() {
        t
          ..pending.remove(pending)
          .._add(sent)
          ..last = sent
          ..lastAt = sent.createdAt;
      });
    } catch (_) {
      update(() => t.pending.remove(pending));
      rethrow;
    }
  }

  /// Contenu d'une photo choisie. `demo` (photo d'exemple, tests) n'a pas de fichier.
  Future<(List<int>, String)> _photoBytes(String path) async {
    if (path == 'demo') return (const [0xFF, 0xD8, 0xFF, 0xD9], 'image/jpeg');
    final bytes = await XFile(path).readAsBytes();
    return (bytes, path.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg');
  }

  void _onChatMessage(MessageDto m) {
    final t = comms.thread(m.conversationId);
    if (t == null) {
      // Nouvelle conversation (ex. le transporteur vient d'accepter) : la liste est rechargée.
      loadConversations().catchError((Object _) {});
      return;
    }
    final mine = m.isMine(comms.userId);
    update(() {
      if (t.loaded) t._add(m);
      t
        ..last = m
        ..lastAt = m.createdAt;
      if (!mine && !t.isSupport && m.senderType == 'USER') t.otherName ??= m.senderName;
      if (!mine && comms.openConversation != t.id) t.unread++;
    });
    if (!mine && comms.openConversation == t.id) readConversation(t.id).catchError((Object _) {});
  }

  void _onChatRead(ChatReadEvent e) {
    final t = comms.thread(e.conversationId);
    if (t == null) return;
    // Mes propres lectures reviennent aussi : on ne les compte pas comme celles de l'autre partie.
    if (e.reader == 'USER' && (comms._selfReads[e.conversationId] ?? 0) > 0) {
      comms._selfReads[e.conversationId] = comms._selfReads[e.conversationId]! - 1;
      return;
    }
    update(() => t.othersReadAt = e.readAt ?? DateTime.now());
  }

  // ───────────── Notifications et push ─────────────

  /// Applique la réponse de `GET /me/notifications` (voir `loadNotifications`).
  void _applyNotifications(ApiPage<InboxItemDto> page) {
    final now = DateTime.now();
    update(() {
      notifsOf(role)
        ..clear()
        ..addAll([
          for (final n in page.items)
            () {
              final target = notifTarget(role, n.event, n.missionId);
              return Notif(
                DateUtils.isSameDay(n.createdAt, now) ? 'Aujourd’hui' : 'Plus tôt',
                target.icon,
                n.title,
                n.body,
                shortTime(n.createdAt, now),
                target.route,
                args: target.args,
                event: n.event,
                unread: !n.read,
                id: n.id,
              );
            }(),
        ]);
      comms.unreadNotifications = page.unread;
    });
  }

  /// Le réglage « Notifications de l'application » change : le jeton est envoyé ou retiré.
  Future<void> setPushEnabled(bool enabled) async {
    update(() => settings['push'] = enabled);
    if (!live) return;
    if (enabled) {
      await _registerPush();
    } else {
      await _unregisterPush();
    }
  }

  /// Après la connexion : autorisation, jeton envoyé au serveur, écoute des notifications.
  Future<void> _registerPush() async {
    final push = comms.push;
    if (push == null || !live || settings['push'] != true || !_api.client.signedIn) return;
    _listenPush(push);
    if (comms.pushToken == null) {
      if (!await push.requestPermission()) return;
      final token = await push.getToken();
      if (token == null) return;
      await _sendPushToken(token);
    }
    if (comms._initialChecked) return;
    comms._initialChecked = true;
    final initial = await push.initialMessage();
    if (initial != null) comms.pendingOpen = initial;
  }

  Future<void> _sendPushToken(String token) async {
    final platform = defaultTargetPlatform == TargetPlatform.iOS ? 'IOS' : 'ANDROID';
    try {
      await _api.registerDevice(token, platform);
      comms.pushToken = token;
    } on ApiException {
      // Réessayé au prochain chargement (reconnexion, relance de l'app).
    }
  }

  Future<void> _unregisterPush() async {
    final token = comms.pushToken;
    if (token == null) return;
    comms.pushToken = null;
    try {
      await _api.removeDevice(token);
    } on ApiException {
      // Le serveur oubliera le jeton quand FCM le dira invalide.
    }
  }

  void _listenPush(PushService push) {
    if (comms._pushSubscriptions.isNotEmpty) return;
    comms._pushSubscriptions.addAll([
      push.onTokenRefresh.listen((token) {
        if (live && _api.client.signedIn && settings['push'] == true) {
          final old = comms.pushToken;
          _sendPushToken(token).then((_) {
            if (old != null && old != token) _api.removeDevice(old).catchError((Object _) {});
          });
        }
      }),
      push.onForeground.listen((m) {
        if (!live || !_api.client.signedIn) return;
        // Les données ont changé côté serveur : on recharge ce que la notification annonce.
        loadNotifications().catchError((Object _) {});
        if (m.event.startsWith('chat.') || m.event.startsWith('support.')) loadConversations().catchError((Object _) {});
        if (settings['push'] == true) comms.onForegroundPush?.call(m);
      }),
      push.onOpened.listen((m) {
        if (live && _api.client.signedIn) comms.onOpenPush?.call(m);
      }),
    ]);
  }

  /// Notification qui a lancé l'app, prise une seule fois (une fois l'accueil affiché).
  PushMessage? takePendingPush() {
    final m = comms.pendingOpen;
    comms.pendingOpen = null;
    return m;
  }

  // ───────────── Signalements ─────────────

  ApiProfile _profile(Role r) => r == Role.chargeur ? ApiProfile.shipper : ApiProfile.carrier;

  Future<void> loadReports(Role r) async {
    if (!live) return;
    final page = await _api.reports(_profile(r));
    update(() {
      comms.reports
        ..clear()
        ..addAll(page.items);
      comms.reportsLoaded = true;
    });
  }

  /// Envoie un signalement : photos déposées avec REPORT_PHOTO (4 au plus), position facultative.
  /// En démonstration, rend nul.
  Future<ReportDto?> sendReport(Role r, {required String category, required String description, List<String> photos = const [], LatLng? location}) async {
    if (!live) return null;
    final keys = <String>[];
    for (final path in photos.take(4)) {
      final (bytes, mime) = await _photoBytes(path);
      keys.add(await _api.uploadFile(FilePurpose.reportPhoto, bytes, mime));
    }
    final report = await _api.createReport(_profile(r), category: category, description: description.trim(), photoKeys: keys, location: location);
    update(() => comms.reports.insert(0, report));
    return report;
  }

  // ───────────── Documents légaux ─────────────

  /// Conditions (`terms`) ou politique de confidentialité (`privacy`) en vigueur.
  Future<LegalDocDto> legalDocument(String type) => _api.legalDocument(type);

  // ───────────── Session ─────────────

  /// Recharge messagerie et notifications (appelé par `refresh`), et enregistre le jeton push.
  /// Une conversation qui ne charge pas ne bloque pas la connexion.
  Future<void> _refreshComms() async {
    try {
      await loadConversations();
    } on ApiException {
      // Sans réseau ou serveur indisponible : la liste se recharge à la prochaine ouverture.
    }
    for (final t in comms.threads.where((t) => t.loaded && t.id == comms.openConversation)) {
      await loadMessages(t.id).catchError((Object _) {});
    }
    await _registerPush().catchError((Object _) {});
  }

  /// Abonnements au temps réel commun (`chat:message`, `chat:read`).
  List<StreamSubscription<Object?>> _commsListeners(Realtime rt) => [
        rt.chatMessage.listen(_onChatMessage),
        rt.chatRead.listen(_onChatRead),
      ];

  /// Juste avant la déconnexion, tant que la session est valide : le jeton push est retiré.
  Future<void> _commsSignOut() async {
    await _unregisterPush();
    await comms.push?.deleteToken();
  }
}
