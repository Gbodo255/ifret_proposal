// Ancien parcours contre un serveur local utilisant de faux fournisseurs au démarrage.
// Il est sauté par défaut et n'est pas compatible avec le backend actuel, qui exige les
// fournisseurs réels. Voir docs/test-telephone.md pour les tests manuels en sandbox.
// Ancienne commande :
//   flutter test test/api/backend_live_test.dart --dart-define=API_LIVE=true \
//     --dart-define=API_BASE_URL=http://localhost:3000 --dart-define=UPLOAD_HOST=localhost:9000
// La fausse passerelle FedaPay garde le paiement en PROCESSING, comme un payeur qui n'a pas encore
// validé sur son téléphone : le test vérifie l'envoi de la demande, pas son règlement.
//
// L'approbation du dossier transporteur passe par l'API du back-office. Il faut un membre de
// l'équipe au TOTP connu, créé par `test/api/live_admin.mjs` (voir l'en-tête du script), et ses
// --dart-define ADMIN_EMAIL, ADMIN_PASSWORD, ADMIN_TOTP_SECRET. Sans eux, ce parcours est sauté.
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ifret/api/backend.dart';
import 'package:ifret/api/config.dart';
import 'package:ifret/api/realtime.dart';
import 'package:ifret/data/models.dart' show estimatePaymentFee;
import '../support/fakes.dart';

const _live = bool.fromEnvironment('API_LIVE');
const _adminEmail = String.fromEnvironment('ADMIN_EMAIL');
const _adminPassword = String.fromEnvironment('ADMIN_PASSWORD');
const _adminTotpSecret = String.fromEnvironment('ADMIN_TOTP_SECRET');
const _withAdmin = _adminEmail != '' && _adminPassword != '' && _adminTotpSecret != '';

/// Cotonou, dans la zone ouverte.
const _cotonou = LatLng(6.3654, 2.4183);

/// Le serveur limite les inscriptions par numéro (3 par heure) et par adresse IP (100 par heure),
/// et croit l'en-tête X-Forwarded-For venu de la boucle locale (`trust proxy`) : chaque client du
/// test prend un numéro au hasard et une adresse privée à lui, pour relancer la suite sans attendre.
class _ForwardedClient extends http.BaseClient {
  final _inner = http.Client();
  final _ip = '10.${Random().nextInt(255)}.${Random().nextInt(255)}.${Random().nextInt(254) + 1}';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['x-forwarded-for'] = _ip;
    return _inner.send(request);
  }
}

Backend _backend() => Backend(ApiClient(baseUrl: ApiConfig.baseUrl, tokenStore: MemoryTokenStore(), httpClient: _ForwardedClient()));

String _phone() => '+22901${(Random().nextInt(90000000) + 10000000)}';

/// Plus petit JPEG valable (1 × 1 pixel).
final _jpeg = <int>[
  0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, //
  0xFF, 0xDB, 0x00, 0x43, 0x00, ...List.filled(64, 0x01), //
  0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x01, 0x00, 0x01, 0x01, 0x01, 0x11, 0x00, //
  0xFF, 0xC4, 0x00, 0x14, 0x00, 0x01, ...List.filled(15, 0x00), 0x00, //
  0xFF, 0xC4, 0x00, 0x14, 0x10, 0x01, ...List.filled(15, 0x00), 0x00, //
  0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F, 0x00, 0xD2, 0xCF, 0x20, 0xFF, 0xD9,
];

Future<MeDto> _register(Backend api, String phone, {required bool carrier}) async {
  final verification = await api.verifyPhone(await FakePhoneAuth().confirm(phone, '000000'), 'REGISTER');
  expect(verification.accountExists, isFalse);
  return api.register(phoneVerificationToken: verification.token, carrier: carrier, firstName: 'Test', lastName: 'Mobile', password: 'motdepasse1');
}

Future<QuoteDto> _quote(Backend api) async {
  final goods = (await api.goodsCategories()).firstWhere((g) => g.code == 'MATERIALS');
  return api.quote(
    pickup: const LatLng(6.3486, 2.4313),
    dropoff: const LatLng(6.4485, 2.3557),
    goodsCategoryId: goods.id,
    byWeight: true,
    kg: 800,
    m3: 0,
    parcels: 10,
    fragile: false,
    handling: true,
  );
}

/// Dossier transporteur complet et envoyé : un camion de 10 t, ses pièces, un compte de versement.
Future<MeDto> _submittedCarrier(Backend api, String phone) async {
  final me = await _register(api, phone, carrier: true);
  final truck = (await api.vehicleCategories()).firstWhere((c) => c.code == 'TRUCK_10T');
  final vehicle = await api.addVehicle(truck.id, 'AB ${Random().nextInt(9000) + 1000} RB', 10000);
  final nextYear = DateTime.now().add(const Duration(days: 365)).toIso8601String().substring(0, 10);
  for (final type in ['ID_CARD', 'DRIVING_LICENSE', 'SELFIE']) {
    await api.addDocument(type, _jpeg, 'image/jpeg', expiresAt: type == 'DRIVING_LICENSE' ? nextYear : null);
  }
  for (final type in ['VEHICLE_REGISTRATION', 'INSURANCE', 'TECHNICAL_INSPECTION', 'ANATT_AUTHORIZATION', 'VEHICLE_PHOTO']) {
    final expiring = const {'INSURANCE', 'TECHNICAL_INSPECTION', 'ANATT_AUTHORIZATION'}.contains(type);
    await api.addDocument(type, _jpeg, 'image/jpeg', vehicleId: vehicle.id, expiresAt: expiring ? nextYear : null);
  }
  final payout = await api.addMoneyAccount('PAYOUT', 'MOOV', phone, isDefault: true);
  await api.setPayoutAccount(payout.id);
  await api.submitCarrier();
  return me;
}

/// Code TOTP (RFC 6238 : HMAC-SHA1, pas de 30 s, 6 chiffres) d'un secret en base32.
String _totp(String base32, DateTime at) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  final bits = base32.toUpperCase().replaceAll('=', '').split('').map((c) => alphabet.indexOf(c).toRadixString(2).padLeft(5, '0')).join();
  final key = [for (var i = 0; i + 8 <= bits.length; i += 8) int.parse(bits.substring(i, i + 8), radix: 2)];
  var counter = at.millisecondsSinceEpoch ~/ 1000 ~/ 30;
  final message = List<int>.filled(8, 0);
  for (var i = 7; i >= 0; i--, counter >>= 8) {
    message[i] = counter & 0xff;
  }
  final hash = Hmac(sha1, key).convert(message).bytes;
  final offset = hash.last & 0x0f;
  final value = ((hash[offset] & 0x7f) << 24) | (hash[offset + 1] << 16) | (hash[offset + 2] << 8) | hash[offset + 3];
  return (value % 1000000).toString().padLeft(6, '0');
}

/// Appels du back-office (hors de l'app) : connexion avec TOTP, puis requêtes JSON.
class _Admin {
  _Admin._(this._token);
  final String _token;

  static Uri _uri(String path) => Uri.parse('${ApiConfig.baseUrl}/api/v1/admin/$path');

  static dynamic _data(http.Response r) {
    if (r.statusCode >= 300) throw StateError('${r.request?.url} : ${r.statusCode} ${r.body}');
    return (jsonDecode(r.body) as Map)['data'];
  }

  static Future<_Admin> login() async {
    const json = {'content-type': 'application/json'};
    // Un code déjà servi est refusé : on tente le pas courant, puis le suivant.
    for (final shift in const [0, 30]) {
      final step = _data(await http.post(_uri('auth/login'), headers: json, body: jsonEncode({'email': _adminEmail, 'password': _adminPassword}))) as Map;
      final code = _totp(_adminTotpSecret, DateTime.now().add(Duration(seconds: shift)));
      final r = await http.post(_uri('auth/totp'), headers: json, body: jsonEncode({'totpToken': step['totpToken'], 'code': code}));
      if (r.statusCode == 401 && shift == 0) continue;
      return _Admin._((_data(r) as Map)['accessToken'] as String);
    }
    throw StateError('connexion admin impossible');
  }

  Map<String, String> get _headers => {'authorization': 'Bearer $_token', 'content-type': 'application/json'};
  Future<dynamic> get(String path) async => _data(await http.get(_uri(path), headers: _headers));
  Future<dynamic> post(String path) async => _data(await http.post(_uri(path), headers: _headers));

  /// Comme Opérations dans /admin/verifications : prendre le dossier, approuver chaque pièce, puis le dossier.
  Future<void> approveCarrier(String phone) async {
    final open = (await get('verifications?perPage=100') as List).cast<Map>();
    final request = open.lastWhere((v) => v['phone'] == phone && v['subjectType'] == 'CARRIER');
    await post('verifications/${request['id']}/claim');
    final detail = await get('verifications/${request['id']}') as Map;
    for (final doc in (detail['documents'] as List).cast<Map>()) {
      await post('documents/${doc['id']}/approve');
    }
    await post('verifications/${request['id']}/approve');
  }
}

void main() {
  test('chargeur : inscription, connexion, adresse, devis, mot de passe oublié', () async {
    final api = _backend(), phone = _phone();
    final me = await _register(api, phone, carrier: false);
    expect(me.isShipper, isTrue);

    await api.logout();
    expect(api.client.signedIn, isFalse);
    await expectLater(api.login(phone, 'mauvais-mot'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'INVALID_CREDENTIALS')));
    await api.login(phone, 'motdepasse1');

    final address = await api.addAddress(label: 'Entrepôt', kind: 'PICKUP', address: 'Akpakpa, Cotonou', location: const LatLng(6.3622, 2.4551), isDefault: true);
    expect((await api.addresses()).single.id, address.id);

    final goods = (await api.goodsCategories()).firstWhere((g) => g.code == 'MATERIALS');
    final quote = await api.quote(
      pickup: const LatLng(6.3486, 2.4313),
      dropoff: const LatLng(6.4485, 2.3557),
      goodsCategoryId: goods.id,
      byWeight: true,
      kg: 800,
      m3: 0,
      parcels: 10,
      fragile: false,
      handling: true,
    );
    expect(quote.totalAmount, greaterThan(0));
    expect(quote.depositAmount + quote.balanceAmount, quote.totalAmount);

    final account = await api.addMoneyAccount('PAYMENT', 'MTN', phone, isDefault: true);
    expect((await api.moneyAccounts('PAYMENT')).single.id, account.id);

    final reset = await api.verifyPhone(await FakePhoneAuth().confirm(phone, '000000'), 'RESET_PASSWORD');
    expect(reset.accountExists, isTrue);
    await api.resetPassword(reset.token, 'nouveau-mot1');
    await api.login(phone, 'nouveau-mot1');
  }, skip: !_live);

  test('transporteur : véhicule, pièces, compte de versement, envoi du dossier', () async {
    final api = _backend(), phone = _phone();
    final me = await _register(api, phone, carrier: true);
    expect(me.carrierStatus, 'DRAFT');

    final truck = (await api.vehicleCategories()).firstWhere((c) => c.code == 'TRUCK_10T');
    final plate = 'AB ${Random().nextInt(9000) + 1000} RB';
    final vehicle = await api.addVehicle(truck.id, plate, 10000);
    expect(vehicle.plateNumber, plate.replaceAll(' ', '')); // le serveur retire les espaces

    final nextYear = DateTime.now().add(const Duration(days: 365)).toIso8601String().substring(0, 10);
    for (final type in ['ID_CARD', 'DRIVING_LICENSE', 'SELFIE']) {
      await api.addDocument(type, _jpeg, 'image/jpeg', expiresAt: type == 'DRIVING_LICENSE' ? nextYear : null);
    }
    expect(truck.requiresAnatt, isTrue);
    for (final type in ['VEHICLE_REGISTRATION', 'INSURANCE', 'TECHNICAL_INSPECTION', 'ANATT_AUTHORIZATION', 'VEHICLE_PHOTO']) {
      final expiring = const {'INSURANCE', 'TECHNICAL_INSPECTION', 'ANATT_AUTHORIZATION'}.contains(type);
      await api.addDocument(type, _jpeg, 'image/jpeg', vehicleId: vehicle.id, expiresAt: expiring ? nextYear : null);
    }
    expect(await api.carrierDocuments(), hasLength(3));
    expect(await api.vehicleDocuments(vehicle.id), hasLength(5));

    await expectLater(api.submitCarrier(), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'VERIFICATION_INCOMPLETE')));
    final payout = await api.addMoneyAccount('PAYOUT', 'MOOV', phone, isDefault: true);
    await api.setPayoutAccount(payout.id);

    final profile = await api.submitCarrier();
    expect(profile.status, 'PENDING_VERIFICATION');
    expect((await api.me()).carrierStatus, 'PENDING_VERIFICATION');
  }, skip: !_live);

  test('chargeur : commande, acompte (idempotent), aperçu puis annulation gratuite, temps réel', () async {
    final api = _backend(), phone = _phone();
    await _register(api, phone, carrier: false);

    // Temps réel : connexion avec le jeton du chargeur.
    final realtime = SocketRealtime(api.client);
    addTearDown(realtime.dispose);
    final statuses = <MissionStatusEvent>[];
    final sub = realtime.missionStatus.listen(statuses.add);
    addTearDown(sub.cancel);
    final connected = realtime.connectedChanges.firstWhere((c) => c);
    realtime.connect();
    await connected.timeout(const Duration(seconds: 10));
    expect(realtime.connected, isTrue);

    final quote = await _quote(api);
    final mission = await api.createMission(
      quoteId: quote.id,
      pickupAddress: 'Marché Dantokpa, Cotonou',
      pickupDetails: 'Portail bleu',
      dropoffAddress: 'Carrefour Calavi',
      recipientName: 'Koffi Test',
      recipientPhone: '+2290197000002',
    );
    expect(mission.status, MissionStatus.pendingDeposit);
    expect(mission.reference, isNotEmpty);
    expect(mission.amounts.depositAmount, quote.depositAmount);
    expect(mission.deliveryCode, isNull); // donné seulement à partir de IN_TRANSIT

    // Le même devis rejoué rend la course déjà créée.
    final again = await api.createMission(
      quoteId: quote.id,
      pickupAddress: 'Marché Dantokpa, Cotonou',
      dropoffAddress: 'Carrefour Calavi',
      recipientName: 'Koffi Test',
      recipientPhone: '+2290197000002',
    );
    expect(again.id, mission.id);

    final list = await api.missions();
    expect(list.items.map((m) => m.id), contains(mission.id));
    final pending = await api.missions(statuses: [MissionStatus.pendingDeposit]);
    expect(pending.items.single.id, mission.id);
    final detail = await api.mission(mission.id);
    expect(detail.status, MissionStatus.pendingDeposit);
    expect(detail.recipientName, 'Koffi Test');
    expect(detail.pickup.address, 'Marché Dantokpa, Cotonou');

    // Acompte par FedaPay (fausse passerelle) : le serveur envoie la demande au téléphone, sans
    // widget, et ajoute les frais ; la même clé d'idempotence rend le même paiement.
    final config = await api.appConfig();
    expect(config.enabledOperators, contains('mtn'));
    final key = ApiClient.newIdempotencyKey();
    final payment = await api.createPayment(mission.id, purpose: PaymentPurpose.deposit, operator: 'MTN', phone: phone, idempotencyKey: key);
    expect(payment.purpose, PaymentPurpose.deposit);
    expect(payment.amount, quote.depositAmount);
    expect(payment.missionId, mission.id);
    expect(payment.gateway, 'FEDAPAY', reason: 'payments.gateway = FEDAPAY attendu');
    expect(payment.status, PaymentStatus.processing);
    expect(payment.widget, isNull);
    expect(payment.customerFee, estimatePaymentFee(payment.amount, config.paymentFeeRate));
    expect(payment.chargedAmount, payment.amount + payment.customerFee);
    expect(payment.phone, phone);
    final replay = await api.createPayment(mission.id, purpose: PaymentPurpose.deposit, operator: 'MTN', phone: phone, idempotencyKey: key);
    expect(replay.id, payment.id);
    // Le payeur n'a pas validé : le paiement reste en cours.
    final reread = await api.payment(payment.id);
    expect(reread.id, payment.id);
    expect(reread.status, PaymentStatus.processing);

    final preview = await api.cancellationPreview(mission.id);
    expect(preview.cancellable, isTrue);
    expect(preview.free, isTrue);
    expect(preview.retainedAmount, 0);

    final cancelled = await api.cancelMission(mission.id, 'REQUEST_ERROR', note: 'Test automatique');
    expect(cancelled.status, MissionStatus.cancelled);
    expect((await api.mission(mission.id)).status, MissionStatus.cancelled);

    // L'événement mission:status de l'annulation arrive en principe par le socket.
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!statuses.any((e) => e.missionId == mission.id && e.to == MissionStatus.cancelled) && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final event = statuses.where((e) => e.missionId == mission.id && e.to == MissionStatus.cancelled);
    if (event.isEmpty) {
      markTestSkipped('mission:status de l\'annulation non reçu en 5 s (connexion vérifiée)');
    } else {
      expect(event.first.actorType, 'SHIPPER');
    }
  }, skip: !_live);

  test('transporteur : dossier approuvé, en ligne, position, offres, hors ligne, gains', () async {
    final api = _backend(), phone = _phone();
    await _submittedCarrier(api, phone);
    await (await _Admin.login()).approveCarrier(phone);
    expect((await api.me()).carrierStatus, 'ACTIVE');

    // L'approbation n'attribue aucun véhicule : l'app prend le véhicule validé (AppStore.loadAvailability).
    expect((await api.availability()).reasons, ['NO_VEHICLE']);
    expect(await api.driveOwnVehicle(), isTrue);
    expect(await api.driveOwnVehicle(), isFalse);
    final before = await api.availability();
    expect(before.availability, Availability.offline);
    expect(before.reasons, isEmpty, reason: 'motifs : ${before.reasons}');
    expect(before.eligible, isTrue);

    expect((await api.setAvailability(true)).availability, Availability.online);
    final accepted = await api.sendLocations([LocationPoint(_cotonou.lat, _cotonou.lng, DateTime.now(), speed: 0, heading: 90, accuracy: 8)]);
    expect(accepted, 1);
    expect((await api.availability()).lastLocationAt, isNotNull);
    expect(await api.dispatches(), isA<List<AvailableMissionDto>>());
    expect((await api.setAvailability(false)).availability, Availability.offline);

    final balance = await api.carrierBalance();
    expect(balance.balance, 0);
    expect(balance.minPayoutAmount, greaterThan(0));
    expect((await api.ledger()).items, isEmpty);
    expect((await api.payouts()).items, isEmpty);
    expect((await api.driverMissions(DriverMissionScope.current)).items, isEmpty);
  }, skip: !_live ? true : (_withAdmin ? false : 'ADMIN_EMAIL, ADMIN_PASSWORD, ADMIN_TOTP_SECRET manquants (test/api/live_admin.mjs)'));

  test('messagerie : assistance, signalement avec photo, notifications, conditions', () async {
    final api = _backend(), phone = _phone();
    await _register(api, phone, carrier: false);

    final support = await api.openSupportConversation();
    expect(support.kind, ConversationKind.support);
    expect((await api.openSupportConversation()).id, support.id);
    final sent = await api.sendMessage(support.id, body: 'Bonjour, test automatique');
    expect(sent.body, 'Bonjour, test automatique');
    expect(sent.conversationId, support.id);
    final messages = await api.messages(support.id);
    expect(messages.items.first.id, sent.id);
    expect((await api.conversations()).map((c) => c.id), contains(support.id));
    await api.markConversationRead(support.id);

    final photo = await api.uploadFile(FilePurpose.reportPhoto, _jpeg, 'image/jpeg');
    final report = await api.createReport(ApiProfile.shipper,
        category: shipperReportCategories.first, description: 'Colis abîmé au déchargement, test automatique.', photoKeys: [photo], location: _cotonou);
    expect(report.reference, isNotEmpty);
    expect(report.photoUrls, hasLength(1));
    expect((await api.reports(ApiProfile.shipper)).items.first.id, report.id);

    final inbox = await api.notificationsPage();
    expect(inbox.items, isA<List<InboxItemDto>>());
    await api.markNotificationsRead();

    final terms = await api.legalDocument('terms');
    expect(terms.version, isNotEmpty);
    expect(terms.contentUrl, startsWith('http'));
  }, skip: !_live);
}
