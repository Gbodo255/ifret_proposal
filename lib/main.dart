import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'api/config.dart';
import 'api/http_log.dart';
import 'api/phone_auth.dart';
import 'app.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ApiConfig.load();
  HttpLog.configure(enabled: ApiConfig.httpLog, maxBody: ApiConfig.httpLogMaxBody);
  _logCrashes();
  HttpLog.write(
    '🚀 i-fret · ENV=${ApiConfig.env} · serveur ${ApiConfig.baseUrl}'
    '${ApiConfig.uploadHost.isEmpty ? '' : ' · envoi de fichiers via ${ApiConfig.uploadHost}'}',
  );
  // Firebase n'est configuré que pour Android et iOS (`flutterfire configure`). Sans lui (web),
  // la vérification par SMS affiche une erreur claire au lieu d'envoyer un code.
  if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    PhoneAuth.firebaseReady = true;
  }
  runApp(const IfretApp());
}

/// Hors release : toute erreur non rattrapée sort dans le terminal avec sa pile complète.
void _logCrashes() {
  if (!HttpLog.enabled) return;
  final flutterDefault = FlutterError.onError;
  FlutterError.onError = (details) {
    HttpLog.write('💥 CRASH (Flutter) · ${details.exceptionAsString()}', [
      if (details.library != null) 'origine : ${details.library}',
      if (details.context != null) 'contexte : ${details.context}',
      '${details.stack ?? 'pas de pile'}',
    ]);
    flutterDefault?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    HttpLog.write('💥 CRASH (async) · ${error.runtimeType} : $error', ['$stack']);
    // Faux : on laisse aussi Flutter l'afficher à sa manière.
    return false;
  };
}
