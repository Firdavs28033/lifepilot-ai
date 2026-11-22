import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/auth/auth_interceptor.dart';
import 'package:lifepilot/core/auth/session_store.dart';
import 'package:lifepilot/core/data/workspace.dart';
import 'package:lifepilot/core/network/api_client.dart';

import '../helpers/test_app.dart';

/// Answers 401 token_expired while the bearer token is stale, 200 otherwise.
class _ExpiringServer implements HttpClientAdapter {
  _ExpiringServer({
    this.alwaysExpired = false,
    this.code = 'token_expired',
    this.requireAuth = false,
  });

  final bool alwaysExpired;

  /// Answers 401 not_authenticated to requests without a bearer token.
  final bool requireAuth;
  final String code;
  final List<RequestOptions> requests = [];
  final List<Object?> authHeaders = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    authHeaders.add(options.headers['Authorization']);
    final auth = options.headers['Authorization'];
    final missing = requireAuth && auth == null;
    final expired = alwaysExpired || auth == 'Bearer stale' || missing;
    return ResponseBody.fromString(
      jsonEncode(
        expired
            ? {
                'error': {'code': missing ? 'not_authenticated' : code, 'message': 'x'},
              }
            : {'ok': true},
      ),
      expired ? 401 : 200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _Tokens implements AccessTokenSource {
  _Tokens({this.token = 'stale', this.next = 'fresh'});

  String? token;
  String? next;
  int refreshes = 0;

  @override
  String? get accessToken => token;

  @override
  Future<String?> refreshAccessToken() async {
    refreshes++;
    token = next;
    return next;
  }
}

ApiClient _client(_ExpiringServer server, _Tokens tokens) {
  final dio = Dio(BaseOptions(baseUrl: 'http://backend.test'))..httpClientAdapter = server;
  late final ApiClient client;
  dio.interceptors.add(AuthInterceptor(tokens, (o) => client.retry(o)));
  client = ApiClient(dio);
  return client;
}

void main() {
  group('AuthInterceptor', () {
    test('adds the bearer token in a header (never in the URL)', () async {
      final server = _ExpiringServer();
      await _client(server, _Tokens(token: 'fresh')).sendJson('GET', '/api/v1/users/me');
      expect(server.requests.single.headers['Authorization'], 'Bearer fresh');
      expect(server.requests.single.uri.toString(), isNot(contains('fresh')));
    });

    test('no token, no header', () async {
      final server = _ExpiringServer();
      await _client(server, _Tokens(token: null)).sendJson('GET', '/api/v1/info');
      expect(server.requests.single.headers.containsKey('Authorization'), isFalse);
    });

    test('expired token on GET: one refresh, one retry', () async {
      final server = _ExpiringServer();
      final tokens = _Tokens();
      final res = await _client(server, tokens).sendJson('GET', '/api/v1/users/me');
      expect(res.data['ok'], isTrue);
      expect(tokens.refreshes, 1);
      expect(server.authHeaders, ['Bearer stale', 'Bearer fresh']);
    });

    test('never loops: a retried request that fails again is returned as an error', () async {
      final server = _ExpiringServer(alwaysExpired: true);
      final tokens = _Tokens();
      await expectLater(
        _client(server, tokens).sendJson('GET', '/api/v1/users/me'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'token_expired')),
      );
      expect(tokens.refreshes, 1);
      expect(server.requests, hasLength(2));
    });

    test('non-idempotent requests are not retried automatically', () async {
      final server = _ExpiringServer();
      final tokens = _Tokens();
      await expectLater(
        _client(server, tokens).sendJson('POST', '/api/v1/auth/change-password', body: {}),
        throwsA(isA<ApiException>()),
      );
      expect(tokens.refreshes, 1); // the token is renewed for the next attempt
      expect(server.requests, hasLength(1));
    });

    test('a failed refresh ends the attempt', () async {
      final server = _ExpiringServer();
      final tokens = _Tokens(next: null);
      await expectLater(
        _client(server, tokens).sendJson('GET', '/api/v1/users/me'),
        throwsA(isA<ApiException>()),
      );
      expect(server.requests, hasLength(1));
    });

    test('a restored session without an access token yet refreshes and retries once', () async {
      // Device finding (Phase 06): the first call after a cold start went out without a
      // token, got not_authenticated and was never retried.
      final server = _ExpiringServer(requireAuth: true);
      final tokens = _Tokens(token: null);
      final res = await _client(server, tokens).sendJson('GET', '/api/v1/ai/status');
      expect(res.data['ok'], isTrue);
      expect(tokens.refreshes, 1);
      expect(server.authHeaders, [null, 'Bearer fresh']);
    });

    test('a guest (no refresh token) gets the 401 without a retry', () async {
      final server = _ExpiringServer(requireAuth: true);
      final tokens = _Tokens(token: null, next: null);
      await expectLater(
        _client(server, tokens).sendJson('GET', '/api/v1/ai/status'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'not_authenticated')),
      );
      expect(server.requests, hasLength(1));
    });

    test('other 401 codes (revoked session) do not trigger a refresh', () async {
      final server = _ExpiringServer(alwaysExpired: true, code: 'session_revoked');
      final tokens = _Tokens();
      await expectLater(
        _client(server, tokens).sendJson('GET', '/api/v1/users/me'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'session_revoked')),
      );
      expect(tokens.refreshes, 0);
    });
  });

  group('StoredSession', () {
    test('round-trips and holds no access token', () {
      const session = StoredSession(
        refreshToken: 'lprt_abc',
        identity: CachedIdentity(userId: 'u1', email: 'a@example.com', emailVerified: true),
      );
      final decoded = StoredSession.decode(session.encode())!;
      expect(decoded.refreshToken, 'lprt_abc');
      expect(decoded.identity.email, 'a@example.com');
      expect(decoded.identity.emailVerified, isTrue);
      expect(jsonDecode(session.encode()), isNot(contains('access_token')));
    });

    test('corrupt or partial data reads as signed out', () {
      for (final raw in [null, '', 'not json', '[]', '{"refresh_token": ""}', '{"user": {}}']) {
        expect(StoredSession.decode(raw), isNull, reason: raw);
      }
    });
  });

  group('WorkspaceRegistry', () {
    test('every account gets its own file; guest data is never re-assigned', () async {
      final prefs = InMemoryPreferencesStore();
      final registry = WorkspaceRegistry(prefs);
      expect(registry.guestFile, 'lifepilot');
      expect(registry.accountFile('a'), isNull);

      final a = await registry.createAccountWorkspace('a');
      final b = await registry.createAccountWorkspace('b');
      // Account workspaces live in accounts/ (excluded from Android backups).
      expect(a, startsWith('accounts/lifepilot_acct_'));
      expect(registry.accountFile('a'), a);
      expect({a, b, registry.guestFile}, hasLength(3));
      expect(registry.guestFile, 'lifepilot');
      await registry.forgetAccount('b');
      expect(registry.accountFile('b'), isNull);
      // Only file names and opaque ids are stored: no tokens or emails.
      expect(prefs.values.values.join(' '), isNot(contains('@')));
    });
  });
}
