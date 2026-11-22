import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_environment.dart';

/// Categorised network failure, independent of Dio, so the UI never
/// depends on transport details.
enum ApiFailureKind { network, timeout, server, client, unknown }

class ApiException implements Exception {
  const ApiException(this.kind, {this.statusCode, this.code});

  final ApiFailureKind kind;
  final int? statusCode;

  /// The `error.code` value from the backend's standard error body, if any.
  final String? code;

  factory ApiException.fromDio(DioException error) {
    final response = error.response;
    final status = response?.statusCode;
    String? code;
    final data = response?.data;
    if (data is Map<String, dynamic>) {
      final err = data['error'];
      if (err is Map<String, dynamic> && err['code'] is String) {
        code = err['code'] as String;
      }
    }
    final kind = switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => ApiFailureKind.timeout,
      DioExceptionType.connectionError => ApiFailureKind.network,
      DioExceptionType.badResponse when status != null && status >= 500 => ApiFailureKind.server,
      DioExceptionType.badResponse => ApiFailureKind.client,
      _ => ApiFailureKind.unknown,
    };
    return ApiException(kind, statusCode: status, code: code);
  }

  @override
  String toString() => 'ApiException($kind, status: $statusCode, code: $code)';
}

/// Thin wrapper around Dio. Cross-cutting concerns (auth headers, token refresh)
/// are interceptors (see `core/auth/auth_interceptor.dart`), not feature code.
///
/// Privacy: no logging interceptor is installed; request/response bodies
/// may contain personal data and must never be logged. Tokens travel only in
/// headers and JSON bodies, never in URLs.
class ApiClient {
  ApiClient(this._dio);

  factory ApiClient.fromEnvironment(
    AppEnvironment env, {
    List<Interceptor> interceptors = const [],
  }) {
    final dio = Dio(
      BaseOptions(
        baseUrl: env.apiBaseUrl.toString(),
        connectTimeout: env.connectTimeout,
        receiveTimeout: env.receiveTimeout,
        responseType: ResponseType.json,
        headers: const {'Accept': 'application/json'},
      ),
    );
    dio.interceptors.addAll(interceptors);
    return ApiClient(dio);
  }

  final Dio _dio;

  /// Sends a GET request and returns the decoded JSON object.
  ///
  /// [acceptStatus] lets callers treat specific non-2xx codes (e.g. 503 from
  /// a readiness probe) as valid responses instead of errors.
  Future<ApiResponse> getJson(String path, {Set<int> acceptStatus = const {}}) async {
    try {
      final response = await _dio.get<Object?>(
        path,
        options: Options(
          validateStatus: (status) =>
              status != null && ((status >= 200 && status < 300) || acceptStatus.contains(status)),
        ),
      );
      final data = response.data;
      return ApiResponse(
        statusCode: response.statusCode ?? 0,
        data: data is Map<String, dynamic> ? data : const {},
        raw: data,
      );
    } on DioException catch (error) {
      throw ApiException.fromDio(error);
    }
  }

  /// Sends [method] with an optional JSON [body]; returns the decoded JSON object
  /// (empty for 204). Non-2xx responses throw [ApiException] with the error code.
  ///
  /// [headers] are added to this request only (e.g. a bearer token bound to one account).
  Future<ApiResponse> sendJson(
    String method,
    String path, {
    Object? body,
    Map<String, String>? headers,
  }) async {
    try {
      final response = await _dio.request<Object?>(
        path,
        data: body,
        options: Options(method: method, contentType: Headers.jsonContentType, headers: headers),
      );
      final data = response.data;
      return ApiResponse(
        statusCode: response.statusCode ?? 0,
        data: data is Map<String, dynamic> ? data : const {},
        raw: data,
      );
    } on DioException catch (error) {
      throw ApiException.fromDio(error);
    }
  }

  /// Re-sends a request unchanged (used by interceptors after a token refresh).
  Future<Response<Object?>> retry(RequestOptions options) => _dio.fetch<Object?>(options);

  void close() => _dio.close(force: true);
}

class ApiResponse {
  const ApiResponse({required this.statusCode, required this.data, this.raw});

  final int statusCode;

  /// The decoded JSON object (empty when the body was not an object).
  final Map<String, dynamic> data;

  /// The decoded JSON body as received (e.g. a list).
  final Object? raw;
}

final apiClientProvider = Provider<ApiClient>((ref) {
  final client = ApiClient.fromEnvironment(ref.watch(appEnvironmentProvider));
  ref.onDispose(client.close);
  return client;
});
