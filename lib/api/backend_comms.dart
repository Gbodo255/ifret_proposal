import 'backend.dart';

/// Appels communs aux deux rôles pour le lot 4 et la suite : messagerie (`/conversations`),
/// notifications paginées, appareils pour le push (`POST/DELETE /me/devices`), signalements
/// (`/reports`) et documents légaux en vigueur (`/legal/*/current`).
///
/// Profil : celui du rôle affiché quand la route l'exige (signalements).
extension BackendComms on Backend {
  // ───────────── Messagerie ─────────────

  /// Mes conversations, avec le dernier message et le nombre de non-lus.
  Future<List<ConversationDto>> conversations() async =>
      [for (final c in await client.get('conversations') as List) ConversationDto.fromJson(c as Json)];

  /// Ouvre (ou retrouve) la conversation avec l'assistance ILT.
  Future<ConversationDto> openSupportConversation() async => ConversationDto.fromJson(await client.post('conversations/support') as Json);

  /// Ouvre (ou retrouve) le chat d'une course. 409 CONFLICT tant qu'aucun transporteur n'a accepté.
  Future<ConversationDto> openMissionConversation(String missionId) async =>
      ConversationDto.fromJson(await client.post('conversations/missions/$missionId') as Json);

  /// Messages, du plus récent au plus ancien. [before] : identifiant du plus ancien déjà affiché.
  /// `meta.nextCursor` donne la page plus ancienne, nul à la fin.
  Future<ApiPage<MessageDto>> messages(String conversationId, {String? before, int limit = 30}) async {
    final page = await client.getPage('conversations/$conversationId/messages', query: {'before': ?before, 'limit': '$limit'});
    return ApiPage([for (final m in page.items) MessageDto.fromJson(m as Json)], page.meta);
  }

  /// Envoie un texte, ou une photo déposée avec [FilePurpose.chatPhoto].
  Future<MessageDto> sendMessage(String conversationId, {String? body, String? photoKey}) async =>
      MessageDto.fromJson(await client.post('conversations/$conversationId/messages', body: {'body': ?body, 'photoKey': ?photoKey}) as Json);

  /// Marque la conversation lue jusqu'à maintenant (l'autre partie reçoit `chat:read`).
  Future<void> markConversationRead(String conversationId) => client.post('conversations/$conversationId/read');

  // ───────────── Notifications et push ─────────────

  /// Notifications, de la plus récente à la plus ancienne ; `meta.unread` : nombre de non-lues.
  Future<ApiPage<InboxItemDto>> notificationsPage({int perPage = 50}) async {
    final page = await client.getPage('me/notifications', query: {'perPage': '$perPage'});
    return ApiPage([for (final n in page.items) InboxItemDto.fromJson(n as Json)], page.meta);
  }

  /// Enregistre le jeton FCM de l'appareil. [platform] : ANDROID ou IOS.
  Future<void> registerDevice(String token, String platform) => client.post('me/devices', body: {'token': token, 'platform': platform});

  /// Plus de push sur cet appareil.
  Future<void> removeDevice(String token) => client.delete('me/devices/${Uri.encodeComponent(token)}');

  // ───────────── Signalements ─────────────

  /// Signale un problème : catégorie du profil actif, description, photos ([FilePurpose.reportPhoto]), position.
  Future<ReportDto> createReport(ApiProfile profile, {required String category, required String description, List<String> photoKeys = const [], LatLng? location}) async =>
      ReportDto.fromJson(await client.post('reports', profile: profile, body: {
        'category': category,
        'description': description,
        if (photoKeys.isNotEmpty) 'photoKeys': photoKeys,
        if (location != null) 'location': location.toJson(),
      }) as Json);

  /// Mes signalements et leur suivi, du plus récent au plus ancien.
  Future<ApiPage<ReportDto>> reports(ApiProfile profile, {int perPage = 50}) async {
    final page = await client.getPage('reports', profile: profile, query: {'perPage': '$perPage'});
    return ApiPage([for (final r in page.items) ReportDto.fromJson(r as Json)], page.meta);
  }

  // ───────────── Documents légaux ─────────────

  /// Version en vigueur. [type] : `terms` ou `privacy`. Le lien du texte ne vaut que quelques minutes.
  Future<LegalDocDto> legalDocument(String type) async => LegalDocDto.fromJson(await client.get('legal/$type/current') as Json);
}
