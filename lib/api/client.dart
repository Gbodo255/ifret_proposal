import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'errors.dart';
import 'http_log.dart';

export 'errors.dart';

/// Profil au nom duquel un appel est fait (en-tête `X-Active-Profile`).
enum ApiProfile { shipper, carrier }

extension on ApiProfile {
  String get header => this == ApiProfile.shipper ? 'SHIPPER' : 'CARRIER';
}

/// Jetons de session : jeton d'accès court, jeton de rafraîchissement long.
class Tokens {
  const Tokens(this.access, this.refresh);
  final String access;
  final String refresh;

  factory Tokens.fromJson(Map<String, dynamic> j) => Tokens(j['accessToken'] as String, j['refreshToken'] as String);
}

/// Où vivent les jetons entre deux lancements.
abstract class TokenStore {
  Future<Tokens?> read();
  Future<void> write(Tokens tokens);
  Future<void> clear();
}

/// Stockage chiffré du téléphone (Keystore Android, trousseau iOS).
class SecureTokenStore implements TokenStore {
  static const _storage = FlutterSecureStorage();
  static const _access = 'ifret.access', _refresh = 'ifret.refresh';

  @override
  Future<Tokens?> read() async {
    final access = await _storage.read(key: _access), refresh = await _storage.read(key: _refresh);
    return access == null || refresh == null ? null : Tokens(access, refresh);
  }

  @override
  Future<void> write(Tokens tokens) async {
    await _storage.write(key: _access, value: tokens.access);
    await _storage.write(key: _refresh, value: tokens.refresh);
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _access);
    await _storage.delete(key: _refresh);
  }
}

/// Stockage en mémoire, pour les tests.
class MemoryTokenStore implements TokenStore {
  Tokens? tokens;
  @override
  Future<Tokens?> read() async => tokens;
  @override
  Future<void> write(Tokens t) async => tokens = t;
  @override
  Future<void> clear() async => tokens = null;
}

/// Client HTTP du serveur i-fret (`/api/v1`).
///
/// Déballe l'enveloppe `{ data }`, transforme `{ error }` en [ApiException], ajoute le jeton
/// d'accès et le renouvelle une fois si le serveur le refuse.
class ApiClient {
  ApiClient({required String baseUrl, required this.tokenStore, http.Client? httpClient, this.timeout = const Duration(seconds: 20)})
      : baseUrl = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl,
        _root = Uri.parse(baseUrl.endsWith('/') ? '${baseUrl}api/v1/' : '$baseUrl/api/v1/'),
        _http = HttpLog.wrap(httpClient ?? http.Client());

  /// Adresse du serveur, sans `/api/v1` ni barre finale (le temps réel s'y connecte aussi).
  final String baseUrl;
  final Uri _root;
  final http.Client _http;
  final TokenStore tokenStore;
  final Duration timeout;

  Tokens? _tokens;
  Future<bool>? _refreshing;

  /// Appelé quand la session ne peut plus être renouvelée : retour à l'accueil.
  void Function()? onSessionExpired;

  /// Appelé à chaque nouveau jeton (connexion, renouvellement) et à la déconnexion (nul) :
  /// le temps réel se reconnecte avec le nouveau jeton.
  final tokenListeners = <void Function(String? accessToken)>[];

  bool get signedIn => _tokens != null;

  /// Jeton d'accès courant, nul hors session.
  String? get accessToken => _tokens?.access;

  /// Reprend la session enregistrée au lancement. Vrai s'il y en a une.
  Future<bool> restore() async => (_tokens = await tokenStore.read()) != null;

  Future<void> saveTokens(Tokens tokens) async {
    _tokens = tokens;
    await tokenStore.write(tokens);
    _tokensChanged();
  }

  Future<void> clearTokens() async {
    _tokens = null;
    await tokenStore.clear();
    _tokensChanged();
  }

  void _tokensChanged() {
    for (final listener in List.of(tokenListeners)) {
      listener(_tokens?.access);
    }
  }

  /// Renouvelle le jeton d'accès (ex. refusé par le temps réel). Faux si la session est perdue.
  Future<bool> refreshSession() => _tokens == null ? Future.value(false) : _refresh();

  /// Clé pour `Idempotency-Key` : la même clé rejouée ne crée pas deux paiements ou deux retraits.
  static String newIdempotencyKey() {
    final random = Random.secure();
    return [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  Future<dynamic> get(String path, {ApiProfile? profile, Map<String, String>? query}) => send('GET', path, profile: profile, query: query);
  Future<dynamic> post(String path, {Object? body, ApiProfile? profile, bool auth = true, String? idempotencyKey}) =>
      send('POST', path, body: body, profile: profile, auth: auth, idempotencyKey: idempotencyKey);
  Future<dynamic> patch(String path, {Object? body, ApiProfile? profile}) => send('PATCH', path, body: body, profile: profile);
  Future<dynamic> put(String path, {Object? body, ApiProfile? profile}) => send('PUT', path, body: body, profile: profile);
  Future<dynamic> delete(String path, {Object? body, ApiProfile? profile}) => send('DELETE', path, body: body, profile: profile);

  /// Envoie la requête et rend le contenu de `data` (nul pour une réponse 204).
  Future<dynamic> send(String method, String path, {Object? body, ApiProfile? profile, Map<String, String>? query, bool auth = true, String? idempotencyKey}) async =>
      (await sendWithMeta(method, path, body: body, profile: profile, query: query, auth: auth, idempotencyKey: idempotencyKey)).data;

  /// Comme [send], mais rend aussi `meta` (pagination, curseur, non-lus).
  Future<({dynamic data, Map<String, dynamic> meta})> sendWithMeta(String method, String path,
      {Object? body, ApiProfile? profile, Map<String, String>? query, bool auth = true, String? idempotencyKey}) async {
    var response = await _once(method, path, body: body, profile: profile, query: query, auth: auth, idempotencyKey: idempotencyKey);
    if (response.statusCode == 401 && auth && _tokens != null && await _refresh()) {
      response = await _once(method, path, body: body, profile: profile, query: query, auth: auth, idempotencyKey: idempotencyKey);
    }
    return _decodeWithMeta(response);
  }

  /// Une page d'une liste (`?page=&perPage=`, ou curseur `before=`) avec son `meta`.
  Future<({List<dynamic> items, Map<String, dynamic> meta})> getPage(String path, {ApiProfile? profile, Map<String, String>? query}) async {
    final r = await sendWithMeta('GET', path, profile: profile, query: query);
    return (items: (r.data as List?) ?? const [], meta: r.meta);
  }

  Future<http.Response> _once(String method, String path, {Object? body, ApiProfile? profile, Map<String, String>? query, required bool auth, String? idempotencyKey}) async {
    final requestId = HttpLog.nextRequestId();
    final request = http.Request(method, _root.resolve(path).replace(queryParameters: query?.isEmpty ?? true ? null : query))
      ..headers['accept'] = 'application/json'
      ..headers['accept-language'] = 'fr'
      ..headers['x-request-id'] = requestId;
    if (body != null) {
      request
        ..headers['content-type'] = 'application/json'
        ..body = jsonEncode(body);
    }
    if (auth && _tokens != null) request.headers['authorization'] = 'Bearer ${_tokens!.access}';
    if (profile != null) request.headers['x-active-profile'] = profile.header;
    if (idempotencyKey != null) request.headers['idempotency-key'] = idempotencyKey;
    final watch = Stopwatch()..start();
    try {
      return await http.Response.fromStream(await _http.send(request).timeout(timeout));
    } on TimeoutException catch (e) {
      HttpLog.failure(method, request.url, e, requestId: requestId, elapsed: watch.elapsed);
      throw ApiException.network(e);
    } on http.ClientException catch (e) {
      HttpLog.failure(method, request.url, e, requestId: requestId, elapsed: watch.elapsed);
      throw ApiException.network(e);
    }
  }

  /// Un seul renouvellement à la fois, même si plusieurs appels échouent ensemble.
  Future<bool> _refresh() => _refreshing ??= () async {
        try {
          final refresh = _tokens?.refresh;
          if (refresh == null) return false;
          final data = await _decode(await _once('POST', 'auth/refresh', body: {'refreshToken': refresh}, auth: false));
          await saveTokens(Tokens.fromJson(data as Map<String, dynamic>));
          return true;
        } on ApiException catch (e) {
          // Réseau absent, serveur en panne ou trop sollicité : la session reste, on réessaiera.
          // Seul un refus du jeton (400, 401, 403) la termine.
          if (e.status != 400 && e.status != 401 && e.status != 403) return false;
          await clearTokens();
          onSessionExpired?.call();
          return false;
        } finally {
          _refreshing = null;
        }
      }();

  dynamic _decode(http.Response response) => _decodeWithMeta(response).data;

  ({dynamic data, Map<String, dynamic> meta}) _decodeWithMeta(http.Response response) {
    final text = utf8.decode(response.bodyBytes);
    final json = text.isEmpty ? null : _tryJson(text);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (json is Map<String, dynamic> && json.containsKey('data')) {
        final meta = json['meta'];
        return (data: json['data'], meta: meta is Map<String, dynamic> ? meta : const <String, dynamic>{});
      }
      return (data: json, meta: const <String, dynamic>{});
    }
    final error = json is Map<String, dynamic> ? json['error'] : null;
    final requestId = (error is Map<String, dynamic> ? error['requestId'] as String? : null) ?? response.headers['x-request-id'];
    final exception = error is Map<String, dynamic>
        ? ApiException(response.statusCode, error['code'] as String? ?? 'UNKNOWN', error['message'] as String? ?? '', details: error['details'], requestId: requestId)
        : ApiException(response.statusCode, 'UNKNOWN', text, requestId: requestId);
    final request = response.request;
    if (request != null) HttpLog.apiError(request.method, request.url, exception.status, exception.code, exception.message, exception.details, requestId);
    throw exception;
  }

  static dynamic _tryJson(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  /// Dépose un fichier sur le lien signé rendu par `POST /files/upload-url`.
  ///
  /// Avec [uploadHost], la requête part vers cet hôte mais garde l'en-tête Host signé
  /// (développement local, voir `ApiConfig.uploadHost`).
  Future<void> upload(String url, Map<String, String> headers, List<int> bytes, {String uploadHost = ''}) async {
    final signed = Uri.parse(url);
    var target = signed;
    if (uploadHost.isNotEmpty) {
      final override = Uri.parse('http://$uploadHost');
      target = signed.replace(host: override.host, port: override.port);
    }
    final send = http.Request('PUT', target)
      ..headers.addAll(headers)
      ..bodyBytes = bytes;
    if (target != signed) send.headers['host'] = signed.hasPort ? '${signed.host}:${signed.port}' : signed.host;
    try {
      final response = await _http.send(send).timeout(const Duration(seconds: 60));
      await response.stream.drain<void>();
      if (response.statusCode >= 300) throw ApiException(response.statusCode, 'UPLOAD_FAILED', 'Upload refused.');
    } on TimeoutException catch (e) {
      HttpLog.failure('PUT', target, e);
      throw ApiException.network(e);
    } on http.ClientException catch (e) {
      HttpLog.failure('PUT', target, e);
      throw ApiException.network(e);
    }
  }
}
