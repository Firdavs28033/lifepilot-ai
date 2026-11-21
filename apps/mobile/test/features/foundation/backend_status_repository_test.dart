import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/network/api_client.dart';
import 'package:lifepilot/features/foundation/data/backend_status_repository.dart';

import '../../helpers/fake_http_adapter.dart';

BackendStatusRepository _repo(FakeHttpAdapter adapter) =>
    BackendStatusRepository(ApiClient(fakeDio(adapter)));

void main() {
  test('200 ready -> connected, and calls the readiness endpoint', () async {
    final adapter = FakeHttpAdapter.respond(200, {
      'status': 'ready',
      'checks': {'database': 'ok', 'redis': 'ok'},
    });
    expect(await _repo(adapter).check(), BackendStatus.connected);
    expect(adapter.requests.single.path, '/health/ready');
  });

  test('503 not_ready -> degraded', () async {
    final adapter = FakeHttpAdapter.respond(503, {
      'status': 'not_ready',
      'checks': {'database': 'unavailable', 'redis': 'ok'},
    });
    expect(await _repo(adapter).check(), BackendStatus.degraded);
  });

  test('connection error -> unreachable', () async {
    final adapter = FakeHttpAdapter.fail(DioExceptionType.connectionError);
    expect(await _repo(adapter).check(), BackendStatus.unreachable);
  });

  test('timeout -> unreachable', () async {
    final adapter = FakeHttpAdapter.fail(DioExceptionType.connectionTimeout);
    expect(await _repo(adapter).check(), BackendStatus.unreachable);
  });

  test('unexpected 500 -> unreachable', () async {
    final adapter = FakeHttpAdapter.respond(500, {
      'error': {'code': 'internal_error', 'message': 'x'},
    });
    expect(await _repo(adapter).check(), BackendStatus.unreachable);
  });

  test('ApiClient maps the standard error body code', () async {
    final client = ApiClient(
      fakeDio(
        FakeHttpAdapter.respond(404, {
          'error': {'code': 'not_found', 'message': 'Resource not found.'},
        }),
      ),
    );
    await expectLater(
      client.getJson('/missing'),
      throwsA(
        isA<ApiException>()
            .having((e) => e.kind, 'kind', ApiFailureKind.client)
            .having((e) => e.statusCode, 'statusCode', 404)
            .having((e) => e.code, 'code', 'not_found'),
      ),
    );
  });
}
