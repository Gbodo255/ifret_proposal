import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'api/phone_auth.dart';
import 'app.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Firebase n'est configuré que pour Android et iOS (`flutterfire configure`) : le web garde la démonstration.
  if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    PhoneAuth.firebaseReady = true;
  }
  runApp(const IfretApp());
}
