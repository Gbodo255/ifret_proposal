import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import 'errors.dart';
import 'http_log.dart';

/// Preuve que le numéro reçoit bien les SMS. Firebase envoie le code, puis rend un jeton
/// d'identité que le serveur vérifie (`POST /auth/phone/verify`) avant de donner son propre
/// jeton de vérification. La session Firebase ne sert qu'à ça : elle est fermée aussitôt.
abstract class PhoneAuth {
  /// Vrai une fois `Firebase.initializeApp` réussi (Android et iOS, voir `main.dart`).
  static bool firebaseReady = false;

  /// Firebase Phone Auth. Sans Firebase initialisé (web, échec au lancement), aucun code ne
  /// peut partir : chaque essai rend une erreur claire à l'utilisateur, sans repli silencieux.
  factory PhoneAuth.fromConfig() => firebaseReady ? FirebasePhoneAuth() : UnavailablePhoneAuth();

  /// Envoie le code par SMS à [phone] (format `+229…`). [resend] : nouveau code au même numéro.
  Future<void> sendCode(String phone, {bool resend = false});

  /// Jeton d'identité Firebase une fois [smsCode] reconnu pour [phone].
  Future<String> confirm(String phone, String smsCode);

  /// Passe à vrai quand Android a reconnu le SMS tout seul : l'écran du code continue sans saisie.
  ValueListenable<bool> get autoVerified;
}

/// Firebase n'a pas pu démarrer : la vérification par SMS est impossible, et l'écran le dit.
class UnavailablePhoneAuth implements PhoneAuth {
  static const _error = ApiException(0, 'SMS_UNAVAILABLE', 'Firebase is not initialized');
  final _auto = ValueNotifier(false);

  @override
  ValueListenable<bool> get autoVerified => _auto;

  @override
  Future<void> sendCode(String phone, {bool resend = false}) async => throw _error;

  @override
  Future<String> confirm(String phone, String smsCode) async => throw _error;
}

/// Firebase Phone Auth.
class FirebasePhoneAuth implements PhoneAuth {
  FirebasePhoneAuth([FirebaseAuth? auth]) : _auth = auth ?? FirebaseAuth.instance {
    // SMS et page reCAPTCHA en français.
    unawaited(_auth.setLanguageCode('fr'));
  }

  final FirebaseAuth _auth;
  final _auto = ValueNotifier(false);
  String? _phone;
  String? _verificationId;
  int? _resendToken;

  /// Jeton déjà obtenu : réutilisé si le serveur n'a pas répondu (le code ne vaut qu'une fois).
  String? _token;

  @override
  ValueListenable<bool> get autoVerified => _auto;

  @override
  Future<void> sendCode(String phone, {bool resend = false}) async {
    if (!resend || phone != _phone) _resendToken = null;
    _phone = phone;
    _verificationId = null;
    _token = null;
    _auto.value = false;
    await _auth.signOut();

    final sent = Completer<void>();
    void done([Object? error]) {
      if (sent.isCompleted) return;
      error == null ? sent.complete() : sent.completeError(error);
    }

    HttpLog.write('[SMS] demande de code Firebase pour $phone${resend ? ' (renvoi)' : ''}');
    await _auth.verifyPhoneNumber(
      phoneNumber: phone,
      forceResendingToken: _resendToken,
      timeout: const Duration(seconds: 60),
      // Android : SMS lu automatiquement, ou numéro validé sans SMS.
      verificationCompleted: (credential) async {
        try {
          await _auth.signInWithCredential(credential);
          _auto.value = true;
        } on FirebaseAuthException catch (e) {
          // Rien de grave : l'utilisateur saisira le code reçu.
          HttpLog.write('[SMS] connexion automatique refusée par Firebase · ${e.code}', [if (e.message != null) e.message!]);
        }
        done();
      },
      verificationFailed: (e) => done(_error(e)),
      codeSent: (verificationId, resendToken) {
        HttpLog.write('[SMS] code envoyé par Firebase à $phone');
        _verificationId = verificationId;
        _resendToken = resendToken;
        done();
      },
      codeAutoRetrievalTimeout: (verificationId) => _verificationId ??= verificationId,
    );
    return sent.future.timeout(const Duration(seconds: 70), onTimeout: () => throw const ApiException(0, 'SMS_FAILED', 'no Firebase callback'));
  }

  @override
  Future<String> confirm(String phone, String smsCode) async {
    if (phone != _phone) throw const ApiException(0, 'SMS_SESSION_EXPIRED', 'other phone');
    final cached = _token;
    if (cached != null) return cached;

    var user = _auth.currentUser;
    if (user == null || user.phoneNumber != phone) {
      final id = _verificationId;
      if (id == null) throw const ApiException(0, 'SMS_SESSION_EXPIRED', 'no verification id');
      try {
        user = (await _auth.signInWithCredential(PhoneAuthProvider.credential(verificationId: id, smsCode: smsCode))).user;
      } on FirebaseAuthException catch (e) {
        throw _error(e);
      }
    }
    final token = await user?.getIdToken();
    await _auth.signOut();
    if (token == null) throw const ApiException(0, 'SMS_FAILED', 'no id token');
    return _token = token;
  }

  static ApiException _error(FirebaseAuthException e) {
    HttpLog.write('[SMS] ⛔ Firebase · ${e.code}', [if (e.message != null) e.message!, if (e.stackTrace != null) '${e.stackTrace}']);
    return _toApi(e);
  }

  static ApiException _toApi(FirebaseAuthException e) => ApiException(
        0,
        switch (e.code) {
          'invalid-verification-code' => 'SMS_INVALID_CODE',
          'session-expired' || 'invalid-verification-id' || 'code-expired' => 'SMS_SESSION_EXPIRED',
          'invalid-phone-number' => 'SMS_INVALID_PHONE',
          'too-many-requests' || 'quota-exceeded' => 'SMS_TOO_MANY',
          'network-request-failed' => 'NETWORK',
          _ => 'SMS_FAILED',
        },
        e.message ?? e.code,
      );
}
