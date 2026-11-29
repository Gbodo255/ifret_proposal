// Parcours réels contre un serveur local (ifret_backend_v2 lancé en Docker, Firebase simulé).
// Sautés par défaut. Pour les lancer :
//   flutter test test/api/backend_live_test.dart --dart-define=API_LIVE=true \
//     --dart-define=API_BASE_URL=http://localhost:3000 --dart-define=UPLOAD_HOST=localhost:9000
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ifret/api/backend.dart';
import 'package:ifret/api/config.dart';
import 'package:ifret/api/phone_auth.dart';

const _live = bool.fromEnvironment('API_LIVE');

Backend _backend() => Backend(ApiClient(baseUrl: ApiConfig.baseUrl, tokenStore: MemoryTokenStore()));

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
}
