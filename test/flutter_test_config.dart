import 'dart:async';

import 'package:ifret/api/http_log.dart';

/// Lu par `flutter test` avant chaque fichier de test : pas de journal HTTP dans la sortie des tests.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  HttpLog.enabled = false;
  await testMain();
}
