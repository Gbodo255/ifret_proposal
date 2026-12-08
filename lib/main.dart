import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'api/phone_auth.dart';
import 'app.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Firebase n'est configuré que pour Android et iOS (`flutterfire configure`). Sans lui (web),
  // la vérification par SMS affiche une erreur claire au lieu d'envoyer un code.
  if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    PhoneAuth.firebaseReady = true;
  }
  runApp(const IfretApp());
}
