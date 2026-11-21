import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Build-time environment configuration, supplied with `--dart-define`.
///
/// ```
/// flutter run --dart-define=APP_ENV=development \
///             --dart-define=API_BASE_URL=http://10.0.2.2:8000
/// ```
///
/// Never put secrets here: anything compiled into a mobile app is
/// extractable by anyone who has the binary.
enum AppFlavor { development, staging, production }

class AppEnvironment {
  const AppEnvironment({
    required this.flavor,
    required this.apiBaseUrl,
    this.connectTimeout = const Duration(seconds: 5),
    this.receiveTimeout = const Duration(seconds: 10),
  });

  factory AppEnvironment.fromDartDefines() {
    return AppEnvironment.parse(
      flavor: const String.fromEnvironment('APP_ENV', defaultValue: 'development'),
      apiBaseUrl: const String.fromEnvironment(
        'API_BASE_URL',
        defaultValue: 'http://127.0.0.1:8000',
      ),
    );
  }

  /// Parses raw values; exposed separately so it can be unit tested.
  factory AppEnvironment.parse({required String flavor, required String apiBaseUrl}) {
    final parsedFlavor = AppFlavor.values.firstWhere(
      (f) => f.name == flavor.trim().toLowerCase(),
      orElse: () => AppFlavor.development,
    );
    final uri = Uri.tryParse(apiBaseUrl.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw ArgumentError.value(apiBaseUrl, 'API_BASE_URL', 'must be an absolute URL');
    }
    if (parsedFlavor == AppFlavor.production && uri.scheme != 'https') {
      throw ArgumentError.value(apiBaseUrl, 'API_BASE_URL', 'production requires https');
    }
    return AppEnvironment(flavor: parsedFlavor, apiBaseUrl: uri);
  }

  final AppFlavor flavor;
  final Uri apiBaseUrl;
  final Duration connectTimeout;
  final Duration receiveTimeout;

  bool get isProduction => flavor == AppFlavor.production;
}

final appEnvironmentProvider = Provider<AppEnvironment>((ref) => AppEnvironment.fromDartDefines());
