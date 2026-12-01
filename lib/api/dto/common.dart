// Types communs : JSON, coordonnées, lecture tolérante des champs, envoi de fichiers.

typedef Json = Map<String, dynamic>;

/// Valeur d'énumération telle que le serveur l'écrit (`PENDING_DEPOSIT`…).
abstract interface class WireEnum {
  String get wire;
}

/// Lit une valeur d'énumération ; une valeur inconnue (serveur plus récent) donne [unknown].
T parseWire<T extends WireEnum>(List<T> values, Object? raw, T unknown) {
  for (final v in values) {
    if (v.wire == raw) return v;
  }
  return unknown;
}

// Lecture tolérante : un champ absent ou nul ne fait pas planter l'écran.
int asInt(Object? v, [int fallback = 0]) => (v as num?)?.toInt() ?? fallback;
int? asIntOrNull(Object? v) => (v as num?)?.toInt();
double? asDoubleOrNull(Object? v) => (v as num?)?.toDouble();
DateTime? asDate(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
DateTime asDateOr(Object? v) => asDate(v) ?? DateTime.fromMillisecondsSinceEpoch(0);
Json asJson(Object? v) => v is Map<String, dynamic> ? v : const {};
Json? asJsonOrNull(Object? v) => v is Map<String, dynamic> ? v : null;
List<String> asStrings(Object? v) => [for (final e in (v as List?) ?? const []) '$e'];
List<T> asList<T>(Object? v, T Function(Json) parse) => [for (final e in (v as List?) ?? const []) parse(e as Json)];

class LatLng {
  const LatLng(this.lat, this.lng);
  final double lat;
  final double lng;

  factory LatLng.fromJson(Json j) => LatLng((j['lat'] as num).toDouble(), (j['lng'] as num).toDouble());
  static LatLng? maybe(Object? v) => v is Map<String, dynamic> && v['lat'] is num && v['lng'] is num ? LatLng.fromJson(v) : null;
  Json toJson() => {'lat': lat, 'lng': lng};
}

/// Usage d'un fichier déposé : décide du dossier de rangement et des types acceptés (JPEG, PNG ; PDF pour DOCUMENT).
enum FilePurpose implements WireEnum {
  document('DOCUMENT'),
  missionPhoto('MISSION_PHOTO'),
  chatPhoto('CHAT_PHOTO'),
  reportPhoto('REPORT_PHOTO'),
  profilePhoto('PROFILE_PHOTO');

  const FilePurpose(this.wire);
  @override
  final String wire;
}

/// Lien signé pour déposer un fichier.
class UploadTicket {
  const UploadTicket(this.key, this.url, this.headers);
  final String key;
  final String url;
  final Map<String, String> headers;

  factory UploadTicket.fromJson(Json j) => UploadTicket(j['key'] as String, j['url'] as String, {
        for (final e in ((j['headers'] as Json?) ?? const {}).entries) e.key: '${e.value}',
      });
}

/// Une page de liste : les éléments et les informations `meta` du serveur.
class ApiPage<T> {
  const ApiPage(this.items, [this.meta = const {}]);
  final List<T> items;
  final Json meta;

  int get page => asInt(meta['page'], 1);
  int get perPage => asInt(meta['perPage'], items.length);
  int get total => asInt(meta['total'], items.length);
  int get totalPages => asInt(meta['totalPages'], 1);

  /// Curseur de la page suivante (messages) ; nul à la fin.
  String? get nextCursor => meta['nextCursor'] as String?;

  /// Nombre de non-lus (notifications).
  int? get unread => asIntOrNull(meta['unread']);

  bool get hasMore => meta.containsKey('nextCursor') ? nextCursor != null : page < totalPages;
}
