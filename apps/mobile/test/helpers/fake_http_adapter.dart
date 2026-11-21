import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// In-memory Dio adapter: returns a canned response or throws, no sockets.
class FakeHttpAdapter implements HttpClientAdapter {
  FakeHttpAdapter.respond(this.statusCode, this.body) : error = null;

  FakeHttpAdapter.fail(DioExceptionType type) : statusCode = 0, body = null, error = type;

  final int statusCode;
  final Object? body;
  final DioExceptionType? error;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (error != null) {
      throw DioException(requestOptions: options, type: error!);
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Dio fakeDio(FakeHttpAdapter adapter) =>
    Dio(BaseOptions(baseUrl: 'http://backend.test'))..httpClientAdapter = adapter;
