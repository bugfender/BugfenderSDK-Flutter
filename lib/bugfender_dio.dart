import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'src/network_logging.dart';

/// Records requests made through a Dio instance on iOS and Android.
///
/// Add this after interceptors that change the request. The existing Dio
/// adapter handles all I/O. Body capture, when enabled, is limited to text and
/// ordinary JSON values. Streams, raw bytes and multipart data are left alone.
class BugfenderDioInterceptor extends Interceptor {
  // Keep the trace out of caller-owned extra data. A skipped response/error
  // callback cannot retain the request once Dio releases it.
  final _traces = Expando<NetworkTrace>();

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (!networkLogging.enabled) {
      handler.next(options);
      return;
    }
    try {
      _traces[options] = NetworkTrace.start(
        method: options.method,
        url: options.uri,
        headers: _headers(options.headers),
        requestBody: () => _body(options.data),
      );
    } catch (_) {
      // Observing a request must never prevent dispatch.
    }
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    _finish(response.requestOptions, response);
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    // Dio also delivers HTTP responses rejected by validateStatus here.
    // Never stringify the exception, which can include a URL or credentials.
    _finish(err.requestOptions, err.response);
    handler.next(err);
  }

  void _finish(RequestOptions options, Response? response) {
    final trace = _traces[options];
    if (trace == null) return;
    _traces[options] = null;
    try {
      final status = response?.statusCode;
      trace.finish(
        statusCode: status,
        failed: response == null,
        headers: response == null ? const {} : _headers(response.headers.map),
        responseBody: status != null && trace.captureResponseBody(status)
            ? _body(response?.data)
            : null,
      );
    } catch (_) {
      // Preserve the original response or exception even if logging fails.
    }
  }
}

Map<String, String> _headers(Map<String, dynamic> headers) {
  final values = <String, String>{};
  for (final entry in headers.entries) {
    final value = entry.value;
    if (value is String || value is num || value is bool) {
      values[entry.key] = value.toString();
    } else if (value is List<String>) {
      values[entry.key] = value.join(', ');
    }
  }
  return values;
}

String? _body(Object? data) {
  if (data is String) return data;
  if (data is List<int> || data is TypedData) return null;
  if (data is! Map && data is! List && data is! num && data is! bool) {
    return null;
  }
  try {
    // Avoid invoking application toJson methods a second time.
    final encoder = JsonUtf8Encoder(null, (_) => throw const FormatException());
    final sink = _BodySink();
    encoder.startChunkedConversion(sink)
      ..add(data)
      ..close();
    return utf8.decode(sink.bytes.takeBytes());
  } catch (_) {
    return null;
  }
}

// Bound extra work even when Dio has decoded a very large JSON response.
class _BodySink implements Sink<List<int>> {
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > NetworkTrace.maxBodyBytes) {
      throw const FormatException();
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}
