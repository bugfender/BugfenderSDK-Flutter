import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'src/network_logging.dart';

/// Records requests on iOS and Android using the supplied client's transport.
///
/// Closing this wrapper also closes the supplied client.
/// Streamed uploads are never read by the logger. Responses with a possible
/// body are logged when the caller reaches EOF, receives a stream error, or
/// cancels the subscription. An unread stream produces no event. Metadata
/// mode forwards chunks without buffering them.
class BugfenderHttpClient extends http.BaseClient {
  BugfenderHttpClient(this._inner);

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final trace = NetworkTrace.start(
      method: request.method,
      url: request.url,
      headers: request.headers,
      requestBody: () {
        if (request is! http.Request ||
            request.bodyBytes.isEmpty ||
            request.bodyBytes.length > NetworkTrace.maxBodyBytes ||
            !_isText(request.headers)) {
          return null;
        }
        try {
          return request.body;
        } on FormatException {
          return null;
        }
      },
    );
    if (trace == null) return _inner.send(request);

    final http.StreamedResponse response;
    try {
      // Only the transport may finalize a single-use request.
      response = await _inner.send(request);
    } catch (_) {
      trace.finish(failed: true);
      rethrow;
    }

    final status = response.statusCode;
    // These responses have no HTTP body to observe. Leave upgraded streams
    // and tunnels untouched, even if they outlive the client.
    if (response.contentLength == 0 ||
        request.method == 'HEAD' ||
        (request.method == 'CONNECT' && status >= 200 && status < 300) ||
        status < 200 ||
        status == 204 ||
        status == 205 ||
        status == 304) {
      trace.finish(statusCode: status, headers: response.headers);
      return response;
    }

    final capture = trace.captureResponseBody(status) &&
        (response.contentLength ?? 0) <= NetworkTrace.maxBodyBytes &&
        _isText(response.headers);
    final stream = _observe(response, trace, capture);
    if (response case http.BaseResponseWithUrl(:final url)) {
      return _ResponseWithUrl(stream, response, url);
    }
    return _Response(stream, response);
  }

  @override
  void close() => _inner.close();
}

bool _isText(Map<String, String> headers) {
  final value = headers['content-type'] ??
      headers.entries
          .where((e) => e.key.toLowerCase() == 'content-type')
          .firstOrNull
          ?.value;
  final type = value?.split(';').first.trim().toLowerCase();
  if (type == 'text/event-stream') return false;
  return type == null ||
      type.startsWith('text/') ||
      type == 'application/json' ||
      type.endsWith('+json') ||
      type == 'application/xml' ||
      type.endsWith('+xml') ||
      type == 'application/x-www-form-urlencoded';
}

Stream<List<int>> _observe(
    http.StreamedResponse response, NetworkTrace trace, bool capture) {
  // Do not subscribe until the caller does. Forward chunks as they arrive,
  // including pause/resume, cancellation, and the original errors and stacks.
  final headers = Map.of(response.headers);
  BytesBuilder? bytes = capture ? BytesBuilder() : null;
  void finish({String? body, bool failed = false}) {
    bytes = null;
    trace.finish(
        statusCode: response.statusCode,
        headers: headers,
        responseBody: body,
        failed: failed);
  }

  StreamSubscription<List<int>>? subscription;
  final out = StreamController<List<int>>(sync: true);
  out.onListen = () {
    subscription = response.stream.listen((chunk) {
      final buffer = bytes;
      if (buffer != null) {
        if (buffer.length + chunk.length <= NetworkTrace.maxBodyBytes) {
          buffer.add(chunk);
        } else {
          // Discard the prefix, but keep watching for a later failure.
          bytes = null;
        }
      }
      out.add(chunk);
    }, onError: (Object error, StackTrace stack) {
      finish(failed: true);
      out.addError(error, stack);
    }, onDone: () {
      subscription = null;
      String? text;
      final buffer = bytes;
      if (buffer != null && buffer.isNotEmpty) {
        try {
          text = utf8.decode(buffer.takeBytes());
        } on FormatException {
          // A binary or unsupported encoding is metadata-only.
        }
      }
      finish(body: text);
      unawaited(out.close());
    });
  };
  out.onPause = () => subscription?.pause();
  out.onResume = () => subscription?.resume();
  out.onCancel = () {
    final active = subscription;
    if (active == null) return null;
    finish();
    return active.cancel();
  };
  return out.stream;
}

// Preserve all public StreamedResponse fields, including optional redirect URL.
class _Response extends http.StreamedResponse {
  _Response(Stream<List<int>> stream, http.StreamedResponse original)
      : super(stream, original.statusCode,
            request: original.request,
            contentLength: original.contentLength,
            headers: original.headers,
            isRedirect: original.isRedirect,
            persistentConnection: original.persistentConnection,
            reasonPhrase: original.reasonPhrase);
}

class _ResponseWithUrl extends _Response implements http.BaseResponseWithUrl {
  _ResponseWithUrl(super.stream, super.original, this.url);

  @override
  final Uri url;
}
