import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';

/// Result of probing the backend readiness endpoint.
enum BackendStatus {
  /// `/health/ready` returned 200.
  connected,

  /// Backend answered 503: the API is up but a dependency is unavailable.
  degraded,

  /// No usable response (network error, timeout, unexpected status).
  unreachable,
}

class BackendStatusRepository {
  const BackendStatusRepository(this._client);

  static const readinessPath = '/health/ready';

  final ApiClient _client;

  Future<BackendStatus> check() async {
    try {
      final response = await _client.getJson(readinessPath, acceptStatus: const {503});
      return response.statusCode == 200 && response.data['status'] == 'ready'
          ? BackendStatus.connected
          : BackendStatus.degraded;
    } on ApiException {
      return BackendStatus.unreachable;
    }
  }
}

final backendStatusRepositoryProvider = Provider<BackendStatusRepository>(
  (ref) => BackendStatusRepository(ref.watch(apiClientProvider)),
);

/// Re-runs when invalidated (e.g. the user taps "Retry").
final backendStatusProvider = FutureProvider.autoDispose<BackendStatus>(
  (ref) => ref.watch(backendStatusRepositoryProvider).check(),
);
