import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Journal des échanges avec le serveur, dans le terminal de `flutter run` (et logcat).
///
/// Chaque requête y laisse la méthode, l'URL complète, les en-têtes, le corps envoyé, puis le
/// statut, la durée et le corps reçu, ou l'erreur avec sa vraie cause. Le même `x-request-id`
/// se retrouve dans les logs du serveur.
///
/// Jamais en release. Réglages dans `.env` : `HTTP_LOG=false` pour le couper,
/// `HTTP_LOG_MAX_BODY=4000` pour la longueur affichée d'un corps. [configure] les applique au
/// lancement, une fois `.env` chargé.
abstract final class HttpLog {
  /// Actif en debug et en profile, sauf `HTTP_LOG=false`. Les tests le coupent.
  static bool enabled = !kReleaseMode;

  /// Caractères affichés d'un corps ; le reste est signalé, pas affiché.
  static int maxBody = 4000;

  /// Applique les réglages de `.env` (déjà chargé).
  static void configure({required bool enabled, required int maxBody}) {
    HttpLog.enabled = !kReleaseMode && enabled;
    HttpLog.maxBody = maxBody;
  }

  /// Sortie, remplacée par les tests.
  static void Function(String line) printer = (line) => debugPrint(line);

  /// Champs JSON et en-têtes jamais affichés en clair.
  static const secretKeys = {'password', 'newpassword', 'currentpassword', 'refreshtoken', 'accesstoken', 'idtoken', 'firebaseidtoken', 'token'};

  static final _session = Random().nextInt(0xffffff).toRadixString(16).padLeft(6, '0');
  static int _count = 0;

  /// Identifiant de requête, envoyé en `x-request-id` et repris par le serveur dans ses logs
  /// et dans `error.requestId`. Format accepté par le serveur : `[A-Za-z0-9._-]{8,64}`.
  static String nextRequestId() => 'm-$_session-${(++_count).toString().padLeft(4, '0')}';

  /// Enveloppe [inner] pour journaliser ses échanges, ou le rend tel quel si le journal est coupé.
  static http.Client wrap(http.Client inner) => enabled ? LoggingClient(inner) : inner;

  /// Écrit un bloc : une ligne de titre, puis le détail en retrait.
  static void write(String title, [Iterable<String> details = const []]) {
    if (!enabled) return;
    printer(title);
    for (final block in details) {
      for (final line in const LineSplitter().convert(block)) {
        printer('    $line');
      }
    }
  }

  /// Erreur rendue par le serveur, déjà décodée.
  static void apiError(String method, Uri url, int status, String code, String message, Object? details, String? requestId) {
    write('⛔ API $method ${url.path} → $status $code${requestId == null ? '' : '  [x-request-id $requestId]'}', [
      if (message.isNotEmpty) 'message : $message',
      if (details != null) 'details : ${body(details)}',
    ]);
  }

  /// Échec sans réponse (délai dépassé, serveur injoignable…), vu par l'appelant.
  static void failure(String method, Uri url, Object error, {String? requestId, Duration? elapsed}) {
    write('✖ $method $url${elapsed == null ? '' : ' · ${elapsed.inMilliseconds} ms'}${requestId == null ? '' : '  [x-request-id $requestId]'}', ['${error.runtimeType} : $error']);
  }

  /// En-têtes, secrets masqués.
  static String headers(Map<String, String> headers) => [for (final e in headers.entries) '${e.key}: ${_maskHeader(e.key, e.value)}'].join('\n');

  static String _maskHeader(String key, String value) {
    final k = key.toLowerCase();
    if (k == 'authorization') {
      final space = value.indexOf(' ');
      final scheme = space < 0 ? '' : value.substring(0, space + 1);
      final secret = space < 0 ? value : value.substring(space + 1);
      return '$scheme…${secret.length > 6 ? secret.substring(secret.length - 6) : ''}';
    }
    if (k == 'cookie' || k == 'set-cookie' || secretKeys.contains(k.replaceAll('-', ''))) return '***';
    return value;
  }

  /// Corps lisible : JSON indenté et masqué, texte brut, ou résumé d'un contenu binaire.
  static String body(Object? value, {String? contentType}) {
    if (value == null) return '(vide)';
    if (value is List<int>) {
      if (value.isEmpty) return '(vide)';
      final type = contentType ?? '';
      final textual = type.isEmpty || type.contains('json') || type.startsWith('text/') || type.contains('xml') || type.contains('x-www-form-urlencoded');
      if (!textual) return '<binaire, ${_size(value.length)}, $type>';
      final bytes = value;
      try {
        value = utf8.decode(bytes);
      } on FormatException {
        return '<binaire, ${_size(bytes.length)}${type.isEmpty ? '' : ', $type'}>';
      }
    }
    String text;
    if (value is String) {
      if (value.isEmpty) return '(vide)';
      final json = _tryJson(value);
      text = json == null ? value : _pretty(json);
    } else {
      text = _pretty(value);
    }
    return _truncate(text);
  }

  static String _pretty(Object? json) {
    try {
      return const JsonEncoder.withIndent('  ').convert(mask(json));
    } on JsonUnsupportedObjectError {
      return json.toString();
    }
  }

  /// Copie de [json] dont les champs secrets sont remplacés par `***`.
  static Object? mask(Object? json) => switch (json) {
    Map() => {for (final e in json.entries) '${e.key}': secretKeys.contains('${e.key}'.toLowerCase()) && e.value != null ? '***' : mask(e.value)},
    List() => [for (final v in json) mask(v)],
    _ => json,
  };

  static String _truncate(String text) => text.length <= maxBody ? text : '${text.substring(0, maxBody)}\n… (+${text.length - maxBody} caractères, HTTP_LOG_MAX_BODY=$maxBody)';

  static String _size(int bytes) => bytes < 1024
      ? '$bytes o'
      : bytes < 1024 * 1024
      ? '${(bytes / 1024).toStringAsFixed(1)} Ko'
      : '${(bytes / 1024 / 1024).toStringAsFixed(1)} Mo';

  static Object? _tryJson(String text) {
    final t = text.trimLeft();
    if (!t.startsWith('{') && !t.startsWith('[')) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }
}

/// Client HTTP qui écrit chaque échange dans [HttpLog] et le transmet sans le changer.
class LoggingClient extends http.BaseClient {
  LoggingClient(this._inner);

  final http.Client _inner;
  static int _seq = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final n = ++_seq;
    final id = request.headers['x-request-id'];
    final tag = '#$n${id == null ? '' : '  [x-request-id $id]'}';
    final sentBody = switch (request) {
      http.Request() => HttpLog.body(request.bodyBytes, contentType: request.headers['content-type']),
      http.MultipartRequest() => '<multipart : ${request.fields.keys.join(', ')}${request.files.isEmpty ? '' : ' + ${request.files.length} fichier(s)'}>',
      _ => '<flux>',
    };
    HttpLog.write('→ ${request.method} ${request.url}  $tag', [
      if (request.headers.isNotEmpty) HttpLog.headers(request.headers),
      if (request is! http.Request || request.bodyBytes.isNotEmpty) sentBody,
    ]);

    final watch = Stopwatch()..start();
    final http.StreamedResponse response;
    final List<int> bytes;
    try {
      response = await _inner.send(request);
      bytes = await response.stream.toBytes();
    } catch (error) {
      HttpLog.write('✖ ${request.method} ${request.url} · ${watch.elapsedMilliseconds} ms  $tag', ['${error.runtimeType} : $error']);
      rethrow;
    }
    final status = response.statusCode;
    final icon = status < 300
        ? '✅'
        : status < 500
        ? '⚠️'
        : '❌';
    final serverId = response.headers['x-request-id'];
    HttpLog.write(
      '$icon ← $status${response.reasonPhrase == null ? '' : ' ${response.reasonPhrase}'} · ${watch.elapsedMilliseconds} ms · ${request.method} ${request.url.path}  #$n'
      '${serverId != null && serverId != id ? '  [x-request-id $serverId]' : ''}',
      [HttpLog.body(bytes, contentType: response.headers['content-type'])],
    );
    return http.StreamedResponse(
      Stream.value(bytes),
      status,
      contentLength: bytes.length,
      request: response.request ?? request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
