import 'package:flutter/foundation.dart';

import 'client.dart';
import 'config.dart';
import 'dto.dart';

export 'backend_carrier.dart';
export 'backend_comms.dart';
export 'backend_shipper.dart';
export 'client.dart';
export 'dto.dart';

/// Les appels au serveur dont l'app a besoin, groupés par domaine.
///
/// Ici : compte, catalogue, adresses, devis, dossier transporteur et dépôt de fichiers (lots 0 à 3).
/// Les lots 4 à 11 sont des extensions, une par domaine : `backend_shipper.dart` (courses du
/// chargeur, paiements), `backend_carrier.dart` (conduite, offres, missions, gains),
/// `backend_comms.dart` (messagerie, notifications, appareils, signalements, documents légaux).
class Backend {
  Backend(this.client);

  factory Backend.fromConfig() => Backend(ApiClient(baseUrl: ApiConfig.baseUrl, tokenStore: SecureTokenStore()));

  final ApiClient client;

  static String? get _platform => switch (defaultTargetPlatform) {
        TargetPlatform.android => 'ANDROID',
        TargetPlatform.iOS => 'IOS',
        _ => null,
      };

  Map<String, Object> get _device => {'platform': ?_platform};

  // ───────────── Auth ─────────────

  /// Échange le jeton Firebase (`PhoneAuth`) contre le jeton de vérification du serveur.
  /// [purpose] : REGISTER, RESET_PASSWORD, CHANGE_PHONE.
  Future<PhoneVerification> verifyPhone(String idToken, String purpose) async =>
      PhoneVerification.fromJson(await client.post('auth/phone/verify', body: {'idToken': idToken, 'purpose': purpose}, auth: false) as Json);

  /// Versions en vigueur des conditions et de la politique de confidentialité.
  Future<(String terms, String privacy)> legalVersions() async {
    final terms = await client.get('legal/terms/current') as Json;
    final privacy = await client.get('legal/privacy/current') as Json;
    return (terms['version'] as String, privacy['version'] as String);
  }

  Future<MeDto> register({
    required String phoneVerificationToken,
    required bool carrier,
    required String firstName,
    required String lastName,
    String? email,
    String? companyName,
    required String password,
  }) async {
    final (terms, privacy) = await legalVersions();
    final hasCompany = companyName != null && companyName.trim().isNotEmpty;
    final data = await client.post('auth/register', auth: false, body: {
      ..._device,
      'phoneVerificationToken': phoneVerificationToken,
      'profile': carrier ? 'CARRIER' : 'SHIPPER',
      'firstName': firstName,
      'lastName': lastName,
      if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
      'accountType': hasCompany ? 'COMPANY' : 'INDIVIDUAL',
      if (hasCompany) 'companyName': companyName.trim(),
      'password': password,
      'acceptedTermsVersion': terms,
      'acceptedPrivacyVersion': privacy,
    }) as Json;
    return _signIn(data);
  }

  Future<MeDto> login(String phone, String password) async =>
      _signIn(await client.post('auth/login', auth: false, body: {..._device, 'phone': phone, 'password': password}) as Json);

  Future<void> resetPassword(String phoneVerificationToken, String newPassword) =>
      client.post('auth/password/reset', auth: false, body: {'phoneVerificationToken': phoneVerificationToken, 'newPassword': newPassword});

  Future<void> logout() async {
    try {
      await client.post('auth/logout');
    } on ApiException {
      // Session déjà fermée côté serveur, ou réseau absent : on oublie les jetons quand même.
    }
    await client.clearTokens();
  }

  Future<MeDto> _signIn(Json data) async {
    await client.saveTokens(Tokens.fromJson(data));
    return MeDto.fromJson(data['user'] as Json);
  }

  // ───────────── Compte ─────────────

  Future<MeDto> me() async => MeDto.fromJson(await client.get('me') as Json);

  Future<MeDto> updateMe({String? firstName, String? lastName, String? email, String? companyName}) async {
    final hasCompany = companyName != null && companyName.trim().isNotEmpty;
    return MeDto.fromJson(await client.patch('me', body: {
      'firstName': ?firstName,
      'lastName': ?lastName,
      if (email != null) 'email': email.trim().isEmpty ? null : email.trim(),
      if (companyName != null) ...{'accountType': hasCompany ? 'COMPANY' : 'INDIVIDUAL', 'companyName': hasCompany ? companyName.trim() : null},
    }) as Json);
  }

  /// Supprime le compte. Refusé (ACCOUNT_DELETION_BLOCKED) tant qu'une course ou un solde est en cours.
  Future<void> deleteMe(String password) => client.delete('me', body: {'password': password});

  Future<void> changePassword(String current, String next) => client.put('me/password', body: {'currentPassword': current, 'newPassword': next});

  /// [purpose] : PAYMENT (chargeur) ou PAYOUT (transporteur).
  Future<List<MoneyAccountDto>> moneyAccounts(String purpose) async =>
      [for (final a in await client.get('me/mobile-money-accounts', query: {'purpose': purpose}) as List) MoneyAccountDto.fromJson(a as Json)];

  Future<MoneyAccountDto> addMoneyAccount(String purpose, String operator, String phone, {bool isDefault = false}) async => MoneyAccountDto.fromJson(
        await client.post('me/mobile-money-accounts', body: {'purpose': purpose, 'operator': operator, 'phone': phone, 'isDefault': isDefault}) as Json,
      );

  Future<MoneyAccountDto> updateMoneyAccount(String id, {String? operator, String? phone, bool? isDefault}) async => MoneyAccountDto.fromJson(
        await client.patch('me/mobile-money-accounts/$id', body: {'operator': ?operator, 'phone': ?phone, 'isDefault': ?isDefault}) as Json,
      );

  Future<void> deleteMoneyAccount(String id) => client.delete('me/mobile-money-accounts/$id');

  Future<List<InboxItemDto>> notifications() async => [for (final n in await client.get('me/notifications') as List) InboxItemDto.fromJson(n as Json)];

  /// Sans [ids] : tout est marqué lu.
  Future<void> markNotificationsRead([List<String>? ids]) => client.post('me/notifications/read', body: {'ids': ?ids});

  // ───────────── Catalogue ─────────────

  Future<AppConfigDto> appConfig() async {
    final data = await client.get('config');
    if (data is! Json || data['paymentFeeRate'] is! num || data['enabledOperators'] is! List) {
      throw const ApiException(502, 'CONFIG_UNAVAILABLE', 'Invalid application configuration.');
    }
    return AppConfigDto.fromJson(data);
  }

  Future<List<VehicleCategoryDto>> vehicleCategories() async =>
      [for (final c in await client.get('catalog/vehicle-categories') as List) VehicleCategoryDto.fromJson(c as Json)];

  Future<List<GoodsCategoryDto>> goodsCategories() async =>
      [for (final c in await client.get('catalog/goods-categories') as List) GoodsCategoryDto.fromJson(c as Json)];

  // ───────────── Chargeur : adresses et devis ─────────────

  static const _shipper = ApiProfile.shipper;

  Future<List<AddressDto>> addresses() async => [for (final a in await client.get('addresses', profile: _shipper) as List) AddressDto.fromJson(a as Json)];

  Json _address({required String label, required String kind, required String address, required LatLng location, String? contactName, bool? isDefault}) => {
        'label': label,
        'kind': kind,
        'address': address,
        'location': location.toJson(),
        'contactName': ?contactName,
        'isDefault': ?isDefault,
      };

  Future<AddressDto> addAddress({required String label, required String kind, required String address, required LatLng location, String? contactName, bool isDefault = false}) async =>
      AddressDto.fromJson(await client.post('addresses', profile: _shipper, body: _address(label: label, kind: kind, address: address, location: location, contactName: contactName, isDefault: isDefault)) as Json);

  Future<AddressDto> updateAddress(String id, {required String label, required String kind, required String address, required LatLng location, String? contactName, bool? isDefault}) async {
    final body = _address(label: label, kind: kind, address: address, location: location, isDefault: isDefault)
      ..['contactName'] = contactName == null || contactName.isEmpty ? null : contactName;
    return AddressDto.fromJson(await client.patch('addresses/$id', profile: _shipper, body: body) as Json);
  }

  Future<void> deleteAddress(String id) => client.delete('addresses/$id', profile: _shipper);

  // ───────────── Adresses : recherche et nom d'un lieu ─────────────

  /// Lieux du Bénin correspondant au texte saisi (5 au plus), du plus pertinent au moins pertinent.
  Future<List<GeoPlaceDto>> geoSearch(String q, {ApiProfile profile = _shipper}) async =>
      asList(await client.get('geo/search', profile: profile, query: {'q': q}), GeoPlaceDto.fromJson);

  /// Nom du lieu à ces coordonnées ; nul si le serveur ne trouve rien (404).
  Future<GeoPlaceDto?> geoReverse(double lat, double lng, {ApiProfile profile = _shipper}) async {
    try {
      return GeoPlaceDto.fromJson(await client.get('geo/reverse', profile: profile, query: {'lat': '$lat', 'lng': '$lng'}) as Json);
    } on ApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  Future<RouteDto> drivingRoute(LatLng origin, LatLng destination) async {
    final data = await client.post('maps/route', profile: _shipper, body: {
        'origin': origin.toJson(),
        'destination': destination.toJson(),
      });
    if (data is! Json || data['distanceM'] is! num || data['durationS'] is! num ||
        (data['distanceM'] as num) < 0 || (data['durationS'] as num) < 0 ||
        data['polyline'] is! String) {
      throw const ApiException(502, 'ROUTE_INVALID', 'Invalid driving route.');
    }
    return RouteDto.fromJson(data);
  }

  Future<QuoteDto> quote({
    required LatLng pickup,
    required LatLng dropoff,
    required String goodsCategoryId,
    required int kg,
    required double m3,
    required int parcels,
    required bool fragile,
    required bool handling,
    DateTime? scheduledAt,
    String? vehicleCategoryId,
    String? promoCode,
  }) async =>
      QuoteDto.fromJson(await client.post('quotes', profile: _shipper, body: {
        'pickup': pickup.toJson(),
        'dropoff': dropoff.toJson(),
        'goodsCategoryId': goodsCategoryId,
        // Poids obligatoire, volume en plus s'il est connu : le véhicule doit porter les deux.
        'loadMeasure': 'WEIGHT',
        'weightKg': kg,
        if (m3 > 0) 'volumeM3': m3,
        'packagesCount': parcels,
        'isFragile': fragile,
        'optionLoading': handling,
        'optionUnloading': handling,
        if (scheduledAt != null) 'scheduledAt': scheduledAt.toUtc().toIso8601String(),
        'vehicleCategoryId': ?vehicleCategoryId,
        if (promoCode != null && promoCode.isNotEmpty) 'promoCode': promoCode,
      }) as Json);

  // ───────────── Fichiers ─────────────

  /// Dépose un fichier sur le stockage et rend sa clé, à donner ensuite dans l'appel métier
  /// (photos de mission, de chat, de signalement, pièces du dossier). JPEG ou PNG, 10 Mo au plus.
  Future<String> uploadFile(FilePurpose purpose, List<int> bytes, String mimeType) async {
    final ticket = UploadTicket.fromJson(await client.post('files/upload-url', body: {'purpose': purpose.wire, 'mimeType': mimeType, 'size': bytes.length}) as Json);
    await client.upload(ticket.url, ticket.headers, bytes, uploadHost: ApiConfig.uploadHost);
    return ticket.key;
  }

  // ───────────── Transporteur : dossier ─────────────

  static const _carrier = ApiProfile.carrier;

  Future<CarrierProfileDto> carrierProfile() async => CarrierProfileDto.fromJson(await client.get('carrier/profile', profile: _carrier) as Json);

  Future<CarrierProfileDto> setPayoutAccount(String accountId) async =>
      CarrierProfileDto.fromJson(await client.patch('carrier/profile', profile: _carrier, body: {'payoutAccountId': accountId}) as Json);

  Future<CarrierProfileDto> submitCarrier() async => CarrierProfileDto.fromJson(await client.post('carrier/verification/submit', profile: _carrier) as Json);

  Future<List<VehicleDto>> vehicles() async => [for (final v in await client.get('carrier/vehicles', profile: _carrier) as List) VehicleDto.fromJson(v as Json)];

  Future<VehicleDto> addVehicle(String categoryId, String plate, int payloadKg) async => VehicleDto.fromJson(
        await client.post('carrier/vehicles', profile: _carrier, body: {'vehicleCategoryId': categoryId, 'plateNumber': plate, 'payloadKg': payloadKg}) as Json,
      );

  Future<VehicleDto> updateVehicle(String id, String categoryId, String plate, int payloadKg) async => VehicleDto.fromJson(
        await client.patch('carrier/vehicles/$id', profile: _carrier, body: {'vehicleCategoryId': categoryId, 'plateNumber': plate, 'payloadKg': payloadKg}) as Json,
      );

  /// Membres de l'équipe, le transporteur lui-même en premier.
  Future<List<TeamDriverDto>> teamDrivers() async =>
      [for (final d in await client.get('carrier/drivers', profile: _carrier) as List) TeamDriverDto.fromJson(d as Json)];

  /// Confie le véhicule [vehicleId] à un membre ACTIVE de l'équipe (ou le reprend avec null).
  Future<VehicleDto> assignVehicle(String vehicleId, String? driverId) async =>
      VehicleDto.fromJson(await client.put('carrier/vehicles/$vehicleId/driver', profile: _carrier, body: {'driverId': driverId}) as Json);

  /// Le transporteur conduit lui-même : l'approbation du dossier ne lui attribue aucun véhicule,
  /// et le serveur refuse alors de le passer en ligne (motif NO_VEHICLE). Sans véhicule, il
  /// prend son premier véhicule validé. Rend vrai si un véhicule vient de lui être attribué.
  Future<bool> driveOwnVehicle() async {
    final owner = (await teamDrivers()).where((d) => d.isOwner).firstOrNull;
    if (owner == null || owner.status != 'ACTIVE' || owner.assignedVehicleId != null) return false;
    final vehicle = (await vehicles()).where((v) => v.status == 'ACTIVE').firstOrNull;
    if (vehicle == null) return false;
    await assignVehicle(vehicle.id, owner.id);
    return true;
  }

  /// Pièces personnelles du transporteur (identité, permis, selfie).
  Future<List<DocumentDto>> carrierDocuments() async =>
      [for (final d in await client.get('carrier/documents', profile: _carrier) as List) DocumentDto.fromJson(d as Json)];

  Future<List<DocumentDto>> vehicleDocuments(String vehicleId) async =>
      [for (final d in await client.get('carrier/vehicles/$vehicleId/documents', profile: _carrier) as List) DocumentDto.fromJson(d as Json)];

  /// Dépose le fichier puis l'attache au dossier : à la personne, ou au véhicule [vehicleId].
  Future<DocumentDto> addDocument(String type, List<int> bytes, String mimeType, {String? vehicleId, String? expiresAt}) async {
    final key = await uploadFile(FilePurpose.document, bytes, mimeType);
    final path = vehicleId == null ? 'carrier/documents' : 'carrier/vehicles/$vehicleId/documents';
    return DocumentDto.fromJson(await client.post(path, profile: _carrier, body: {'type': type, 'fileKey': key, 'expiresAt': ?expiresAt}) as Json);
  }
}
