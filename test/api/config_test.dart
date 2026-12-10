import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ifret/api/config.dart';

void main() {
  test('.env donne l’environnement et le serveur', () {
    dotenv.loadFromString(envString: 'ENV=staging\nUPLOAD_HOST=\nHTTP_LOG=false\nHTTP_LOG_MAX_BODY=800');
    expect(ApiConfig.env, 'staging');
    expect(ApiConfig.baseUrl, 'https://api-staging.i-fret.com');
    expect(ApiConfig.uploadHost, '');
    expect(ApiConfig.httpLog, isFalse);
    expect(ApiConfig.httpLogMaxBody, 800);
  });

  test('API_BASE_URL remplace l’adresse de ENV', () {
    dotenv.loadFromString(envString: 'ENV=prod\nAPI_BASE_URL=http://192.168.1.20:3000');
    expect(ApiConfig.baseUrl, 'http://192.168.1.20:3000');
  });

  test('une --dart-define passée l’emporte sur .env', () {
    dotenv.loadFromString(envString: 'ENV=staging');
    expect(ApiConfig.value('ENV', 'prod', 'local'), 'prod');
    expect(ApiConfig.value('ENV', '', 'local'), 'staging');
    expect(ApiConfig.value('ABSENT', '', 'local'), 'local');
  });

  test('ENV inconnu : arrêt clair', () {
    dotenv.loadFromString(envString: 'ENV=demo');
    expect(() => ApiConfig.baseUrl, throwsStateError);
  });
}
