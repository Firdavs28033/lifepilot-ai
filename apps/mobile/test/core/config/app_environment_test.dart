import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/config/app_environment.dart';

void main() {
  group('AppEnvironment.parse', () {
    test('parses flavor and base URL', () {
      final env = AppEnvironment.parse(flavor: 'Staging', apiBaseUrl: 'https://api.example.test');
      expect(env.flavor, AppFlavor.staging);
      expect(env.apiBaseUrl.host, 'api.example.test');
      expect(env.isProduction, isFalse);
    });

    test('unknown flavor falls back to development', () {
      final env = AppEnvironment.parse(flavor: 'weird', apiBaseUrl: 'http://127.0.0.1:8000');
      expect(env.flavor, AppFlavor.development);
    });

    test('rejects a relative or empty URL', () {
      expect(
        () => AppEnvironment.parse(flavor: 'development', apiBaseUrl: '/api'),
        throwsArgumentError,
      );
      expect(
        () => AppEnvironment.parse(flavor: 'development', apiBaseUrl: ''),
        throwsArgumentError,
      );
    });

    test('production requires https', () {
      expect(
        () => AppEnvironment.parse(flavor: 'production', apiBaseUrl: 'http://api.example.test'),
        throwsArgumentError,
      );
      final env = AppEnvironment.parse(
        flavor: 'production',
        apiBaseUrl: 'https://api.example.test',
      );
      expect(env.isProduction, isTrue);
    });
  });
}
