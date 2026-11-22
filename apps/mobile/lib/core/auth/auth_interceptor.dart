import 'package:dio/dio.dart';

/// Supplies the in-memory access token and performs a token refresh.
abstract interface class AccessTokenSource {
  /// Current access token, or null when signed out.
  String? get accessToken;

  /// Refreshes the session and returns the new access token, or null if the
  /// session can no longer be refreshed. Implementations are single-flight.
  Future<String?> refreshAccessToken();
}

/// Adds `Authorization: Bearer …` and recovers from an expired access token.
///
/// On `401 token_expired` it awaits **one** shared refresh and retries the request
/// once, only for idempotent methods. It never loops: a retried request that fails
/// again is returned as-is, and a failed refresh ends the attempt.
class AuthInterceptor extends Interceptor {
  AuthInterceptor(this._tokens, this._retry);

  final AccessTokenSource _tokens;

  /// Sends the retried request (normally the same Dio instance).
  final Future<Response<Object?>> Function(RequestOptions options) _retry;

  static const _retriedKey = 'lifepilot.auth.retried';
  static const _idempotent = {'GET', 'HEAD', 'DELETE', 'PUT', 'OPTIONS'};

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final token = _tokens.accessToken;
    if (token != null) options.headers['Authorization'] = 'Bearer $token';
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final options = err.requestOptions;
    if (!_needsRefresh(err) || options.extra[_retriedKey] == true) {
      return handler.next(err);
    }
    final fresh = await _tokens.refreshAccessToken();
    if (fresh == null || !_idempotent.contains(options.method.toUpperCase())) {
      return handler.next(err);
    }
    options.extra[_retriedKey] = true;
    options.headers['Authorization'] = 'Bearer $fresh';
    try {
      handler.resolve(await _retry(options));
    } on DioException catch (retryError) {
      handler.next(retryError);
    }
  }

  /// An expired token, or a request sent before a restored session had an access token
  /// (the first calls after a cold start). For guests the refresh returns null at once.
  static bool _needsRefresh(DioException err) {
    final response = err.response;
    if (response?.statusCode != 401) return false;
    final data = response?.data;
    final code = data is Map && data['error'] is Map ? (data['error'] as Map)['code'] : null;
    if (code == 'token_expired') return true;
    return code == 'not_authenticated' && !err.requestOptions.headers.containsKey('Authorization');
  }
}
