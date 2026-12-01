// Messagerie, signalements, réclamations et documents légaux (lots 4 et 9).

import 'common.dart';

enum ConversationKind implements WireEnum {
  mission('MISSION'),
  support('SUPPORT'),
  unknown('');

  const ConversationKind(this.wire);
  @override
  final String wire;
  static ConversationKind parse(Object? raw) => parseWire(values, raw, unknown);
}

enum MessageKind implements WireEnum {
  text('TEXT'),
  photo('PHOTO'),
  system('SYSTEM'),
  unknown('');

  const MessageKind(this.wire);
  @override
  final String wire;
  static MessageKind parse(Object? raw) => parseWire(values, raw, unknown);
}

class MessageDto {
  const MessageDto({required this.id, required this.conversationId, required this.kind, required this.senderType, this.senderUserId, this.senderName, this.body, this.photoUrl, required this.createdAt});
  final String id;
  final String conversationId;
  final MessageKind kind;

  /// USER, SUPPORT ou SYSTEM.
  final String senderType;
  final String? senderUserId;
  final String? senderName;
  final String? body;

  /// Lien signé, valable quelques minutes.
  final String? photoUrl;
  final DateTime createdAt;

  /// Écrit par l'utilisateur connecté.
  bool isMine(String? myUserId) => senderType == 'USER' && senderUserId != null && senderUserId == myUserId;

  factory MessageDto.fromJson(Json j) => MessageDto(
        id: '${j['id']}',
        conversationId: '${j['conversationId'] ?? ''}',
        kind: MessageKind.parse(j['kind']),
        senderType: '${j['senderType'] ?? 'USER'}',
        senderUserId: j['senderUserId'] as String?,
        senderName: j['senderName'] as String?,
        body: j['body'] as String?,
        photoUrl: j['photoUrl'] as String?,
        createdAt: asDateOr(j['createdAt']),
      );
}

class ConversationDto {
  const ConversationDto({required this.id, required this.kind, this.missionId, this.lastMessage, this.lastMessageAt, required this.unreadCount, this.closedAt, required this.createdAt});
  final String id;
  final ConversationKind kind;
  final String? missionId;
  final MessageDto? lastMessage;
  final DateTime? lastMessageAt;
  final int unreadCount;

  /// Fermée (chat de mission, 48 h après la livraison) : lecture seule.
  final DateTime? closedAt;
  final DateTime createdAt;

  factory ConversationDto.fromJson(Json j) => ConversationDto(
        id: '${j['id']}',
        kind: ConversationKind.parse(j['kind']),
        missionId: j['missionId'] as String?,
        lastMessage: j['lastMessage'] is Map ? MessageDto.fromJson(j['lastMessage'] as Json) : null,
        lastMessageAt: asDate(j['lastMessageAt']),
        unreadCount: asInt(j['unreadCount']),
        closedAt: asDate(j['closedAt']),
        createdAt: asDateOr(j['createdAt']),
      );
}

enum ReportStatus implements WireEnum {
  open('OPEN'),
  inProgress('IN_PROGRESS'),
  resolved('RESOLVED'),
  unknown('');

  const ReportStatus(this.wire);
  @override
  final String wire;
  static ReportStatus parse(Object? raw) => parseWire(values, raw, unknown);
}

/// Catégories de signalement proposées au chargeur.
const shipperReportCategories = ['GOODS_DAMAGED', 'MISSING_PACKAGE', 'MAJOR_DELAY', 'PAYMENT_ISSUE', 'DRIVER_BEHAVIOR', 'OTHER'];

/// Catégories de signalement proposées au transporteur.
const carrierReportCategories = ['VEHICLE_BREAKDOWN', 'ACCIDENT', 'ROAD_DELAY', 'RECIPIENT_ABSENT', 'GOODS_REFUSED', 'OTHER'];

class ReportDto {
  const ReportDto({required this.id, required this.reference, required this.category, required this.description, required this.status, this.photoUrls = const [], this.location, this.resolutionNote, required this.createdAt, this.resolvedAt});
  final String id;

  /// SIG-2611-0042.
  final String reference;
  final String category;
  final String description;
  final ReportStatus status;
  final List<String> photoUrls;
  final LatLng? location;
  final String? resolutionNote;
  final DateTime createdAt;
  final DateTime? resolvedAt;

  factory ReportDto.fromJson(Json j) => ReportDto(
        id: '${j['id']}',
        reference: '${j['reference'] ?? ''}',
        category: '${j['category'] ?? 'OTHER'}',
        description: '${j['description'] ?? ''}',
        status: ReportStatus.parse(j['status']),
        photoUrls: asStrings(j['photoUrls']),
        location: LatLng.maybe(j['location']),
        resolutionNote: j['resolutionNote'] as String?,
        createdAt: asDateOr(j['createdAt']),
        resolvedAt: asDate(j['resolvedAt']),
      );
}

enum DisputeStatus implements WireEnum {
  open('OPEN'),
  awaitingInfo('AWAITING_INFO'),
  resolved('RESOLVED'),
  unknown('');

  const DisputeStatus(this.wire);
  @override
  final String wire;
  static DisputeStatus parse(Object? raw) => parseWire(values, raw, unknown);
}

/// Réclamation sur une course, ouverte dans les 48 h après la livraison.
class DisputeDto {
  const DisputeDto({required this.id, required this.reference, required this.missionId, required this.status, required this.openedByRole, required this.description, this.decision, this.refundAmount, this.offsetAmount, this.decidedAt, required this.createdAt});
  final String id;

  /// LI-…
  final String reference;
  final String missionId;
  final DisputeStatus status;
  final String openedByRole;
  final String description;

  /// PAY_CARRIER, PARTIAL_REFUND, FULL_REFUND, CARRIER_PENALTY, CLOSED_NO_ACTION.
  final String? decision;
  final int? refundAmount;
  final int? offsetAmount;
  final DateTime? decidedAt;
  final DateTime createdAt;

  factory DisputeDto.fromJson(Json j) => DisputeDto(
        id: '${j['id']}',
        reference: '${j['reference'] ?? ''}',
        missionId: '${j['missionId'] ?? ''}',
        status: DisputeStatus.parse(j['status']),
        openedByRole: '${j['openedByRole'] ?? ''}',
        description: '${j['description'] ?? ''}',
        decision: j['decision'] as String?,
        refundAmount: asIntOrNull(j['refundAmount']),
        offsetAmount: asIntOrNull(j['offsetAmount']),
        decidedAt: asDate(j['decidedAt']),
        createdAt: asDateOr(j['createdAt']),
      );
}

/// Conditions d'utilisation (TERMS) ou politique de confidentialité (PRIVACY) en vigueur.
class LegalDocDto {
  const LegalDocDto(this.type, this.version, this.publishedAt, this.contentUrl);
  final String type;
  final String version;
  final DateTime? publishedAt;
  final String contentUrl;

  factory LegalDocDto.fromJson(Json j) => LegalDocDto('${j['type']}', '${j['version']}', asDate(j['publishedAt']), '${j['contentUrl'] ?? ''}');
}
