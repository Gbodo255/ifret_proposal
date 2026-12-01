import 'backend.dart';

/// Appels du chargeur pour les lots 6 à 9 : commande d'une course (`POST /missions`), liste et
/// détail, annulation (aperçu puis annulation), reçus, ajustements (accepter, refuser), notation,
/// réclamation, et paiements (`POST /missions/:id/payments`, `/payments/:id/check`,
/// `GET /payments/:id`) : FedaPay par défaut, KKiaPay en secours.
///
/// Profil : `ApiProfile.shipper`. Paiements : `idempotencyKey` obligatoire
/// (`ApiClient.newIdempotencyKey()`, la même clé pour rejouer la même tentative).
extension BackendShipper on Backend {
  static const _p = ApiProfile.shipper;

  // ───────────── Courses ─────────────

  /// Commande la course chiffrée par [quoteId] : PENDING_DEPOSIT (ou SEARCHING sans acompte).
  /// Le même devis rejoué rend la course déjà créée. Erreurs : 422 QUOTE_EXPIRED, 409 OUTSTANDING_BALANCE…
  Future<MissionDto> createMission({
    required String quoteId,
    required String pickupAddress,
    String? pickupDetails,
    required String dropoffAddress,
    String? dropoffDetails,
    required String recipientName,
    required String recipientPhone,
    List<String> goodsPhotoKeys = const [],
    DateTime? scheduledAt,
  }) async =>
      MissionDto.fromJson(await client.post('missions', profile: _p, body: {
        'quoteId': quoteId,
        'pickupAddress': pickupAddress,
        if (pickupDetails != null && pickupDetails.trim().isNotEmpty) 'pickupDetails': pickupDetails.trim(),
        'dropoffAddress': dropoffAddress,
        if (dropoffDetails != null && dropoffDetails.trim().isNotEmpty) 'dropoffDetails': dropoffDetails.trim(),
        'recipientName': recipientName,
        'recipientPhone': recipientPhone,
        if (goodsPhotoKeys.isNotEmpty) 'goodsPhotoKeys': goodsPhotoKeys,
        if (scheduledAt != null) 'scheduledAt': scheduledAt.toUtc().toIso8601String(),
      }) as Json);

  /// Mes courses, les plus récentes d'abord. [statuses] : filtre (liste séparée par des virgules).
  Future<ApiPage<MissionSummaryDto>> missions({List<MissionStatus> statuses = const [], int page = 1, int perPage = 20}) async {
    final r = await client.getPage('missions', profile: _p, query: {
      'page': '$page',
      'perPage': '$perPage',
      if (statuses.isNotEmpty) 'status': statuses.map((s) => s.wire).join(','),
    });
    return ApiPage([for (final m in r.items) MissionSummaryDto.fromJson(m as Json)], r.meta);
  }

  Future<MissionDto> mission(String id) async => MissionDto.fromJson(await client.get('missions/$id', profile: _p) as Json);

  Future<CancellationPreviewDto> cancellationPreview(String id) async =>
      CancellationPreviewDto.fromJson(await client.get('missions/$id/cancellation-preview', profile: _p) as Json);

  /// [reason] : un des [shipperCancelReasons].
  Future<MissionDto> cancelMission(String id, String reason, {String? note}) async => MissionDto.fromJson(await client.post('missions/$id/cancel', profile: _p, body: {
        'reason': reason,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      }) as Json);

  /// Lien du reçu PDF. [kind] : DEPOSIT ou BALANCE. 409 RESOURCE_BUSY tant qu'il se prépare.
  Future<ReceiptDto> receipt(String id, String kind) async => ReceiptDto.fromJson(await client.get('missions/$id/receipt', profile: _p, query: {'kind': kind}) as Json);

  // ───────────── Ajustements, notation, réclamation ─────────────

  Future<AdjustmentDto> acceptAdjustment(String missionId, String adjustmentId) async =>
      AdjustmentDto.fromJson(await client.post('missions/$missionId/adjustments/$adjustmentId/accept', profile: _p) as Json);

  /// Refus motivé : ILT arbitre.
  Future<AdjustmentDto> refuseAdjustment(String missionId, String adjustmentId, String note) async =>
      AdjustmentDto.fromJson(await client.post('missions/$missionId/adjustments/$adjustmentId/refuse', profile: _p, body: {'note': note.trim()}) as Json);

  Future<RatingDto> rateMission(String id, RatingRequest rating) async => RatingDto.fromJson(await client.post('missions/$id/rating', profile: _p, body: rating.toJson()) as Json);

  /// Réclamation, dans les 48 h après la livraison. [description] : 10 à 2 000 caractères.
  Future<DisputeDto> openDispute(String missionId, String description) async =>
      DisputeDto.fromJson(await client.post('missions/$missionId/disputes', profile: _p, body: {'description': description.trim()}) as Json);

  Future<List<DisputeDto>> disputes(String missionId) async =>
      [for (final d in (await client.get('missions/$missionId/disputes', profile: _p) as List?) ?? const []) DisputeDto.fromJson(d as Json)];

  // ───────────── Paiements ─────────────

  /// Ouvre un paiement : acompte, solde ou reste dû (BALANCE). Montant calculé par le serveur.
  /// [operator] : MTN, MOOV ou CELTIIS ; [phone] au format E.164, le numéro à débiter. Solde sur place :
  /// [qrToken] ou [shortCode]. Avec FedaPay, le serveur envoie la demande sur ce téléphone (pas de widget).
  Future<PaymentDto> createPayment(
    String missionId, {
    required PaymentPurpose purpose,
    required String operator,
    required String phone,
    String? qrToken,
    String? shortCode,
    required String idempotencyKey,
  }) async =>
      PaymentDto.fromJson(await client.post('missions/$missionId/payments', profile: _p, idempotencyKey: idempotencyKey, body: {
        'purpose': purpose.wire,
        'operator': operator,
        'phone': phone,
        'qrToken': ?qrToken,
        'shortCode': ?shortCode,
      }) as Json);

  /// Demande au serveur de relire le statut chez KKiaPay, à la fermeture du widget (secours KKiaPay).
  Future<PaymentDto> checkPayment(String paymentId, {String? transactionId}) async =>
      PaymentDto.fromJson(await client.post('payments/$paymentId/check', profile: _p, body: {'transactionId': ?transactionId}) as Json);

  Future<PaymentDto> payment(String paymentId) async => PaymentDto.fromJson(await client.get('payments/$paymentId', profile: _p) as Json);
}
