import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../flutter_bugfender.dart';

// Only the mobile method channel updates these settings. The web SDK already
// instruments the browser transport. Both Dart adapters share one rate limit.
final networkLogging = NetworkLogging();

class NetworkLogging {
  bool enabled = false;
  bool captureBodies = false;
  bool captureErrorResponseBodies = false;
  NetworkLoggingRequestObfuscationHandler? requestHandler;
  NetworkLoggingResponseObfuscationHandler? responseHandler;
  List<Pattern> _allow = const [];
  List<Pattern> _deny = const [];
  int? maxRequestsPerMinute;
  int _minute = 0;
  int _count = 0;

  void setFilter(List<String>? allowlist, List<String>? denylist) {
    _allow = _patterns(allowlist);
    _deny = _patterns(denylist);
  }

  // Plain patterns are substrings. With '*' the whole URL must match.
  static List<Pattern> _patterns(List<String>? patterns) {
    return [
      for (final pattern in patterns?.map((s) => s.trim()) ?? const <String>[])
        if (pattern.isNotEmpty)
          if (pattern.contains('*'))
            RegExp('^${pattern.split('*').map(RegExp.escape).join('.*')}' r'$')
          else
            pattern,
    ];
  }

  bool _allows(String url, String displayUrl) =>
      enabled &&
      (_allow.isEmpty || _allow.any(url.contains)) &&
      !_deny.any(url.contains) &&
      (url == displayUrl || !_deny.any(displayUrl.contains));

  bool _takeSlot(int startTime) {
    final limit = maxRequestsPerMinute;
    if (limit == null) return true;
    final minute = startTime ~/ Duration.millisecondsPerMinute;
    if (_minute != minute) {
      _minute = minute;
      _count = 0;
    }
    return ++_count <= limit;
  }
}

/// One observed exchange. Never send a raw URL, header, body or exception to
/// the platform for later processing. Only the final redacted JSON crosses it.
class NetworkTrace {
  static const maxBodyBytes = 4096;
  static const _sensitiveHeaders = {
    'authorization',
    'proxy-authorization',
    'cookie',
    'set-cookie',
    'x-api-key',
    'x-auth-token',
  };

  final String _method;
  final String _url;
  final String _displayUrl;
  final int _startTime;
  final NetworkRequestData _request;
  final _watch = Stopwatch()..start();
  final _full = networkLogging.captureBodies;
  final _errors = networkLogging.captureErrorResponseBodies;
  final _requestHandler = networkLogging.requestHandler;
  final _responseHandler = networkLogging.responseHandler;

  NetworkTrace._(this._method, this._url, this._displayUrl, this._startTime,
      this._request);

  /// Mask sensitive headers even if a callback substitutes a different map.
  /// Use the same rule for native callback replies and Dart events.
  static Map<String, String> maskHeaders(Map<String, String> headers) =>
      headers.map((key, value) => MapEntry(
          key,
          _sensitiveHeaders.contains(key.toLowerCase())
              ? '[redacted]'
              : value));

  // Never send a partial body to a JSON-based redactor.
  static String? _bounded(String? body) {
    if (body == null || body.length > maxBodyBytes) return null;
    return utf8.encode(body).length <= maxBodyBytes ? body : null;
  }

  static NetworkTrace? start({
    required String method,
    required Uri url,
    required Map<String, String> headers,
    String? Function()? requestBody,
  }) {
    if (!networkLogging.enabled) return null;
    try {
      final original = url.toString();
      // Credentials and fragments must not bypass an anchored deny pattern.
      final safeUrl = url.userInfo.isEmpty && !url.hasFragment
          ? original
          : url.replace(userInfo: '').removeFragment().toString();
      final start = DateTime.now().millisecondsSinceEpoch;
      if (!networkLogging._allows(original, safeUrl) ||
          !networkLogging._takeSlot(start)) {
        return null;
      }

      final copy = maskHeaders(headers);
      final body =
          networkLogging.captureBodies ? _bounded(requestBody?.call()) : null;
      final request =
          networkLogging.requestHandler?.call(safeUrl, copy, body) ??
              NetworkRequestData(url: safeUrl, headers: copy, body: body);
      return NetworkTrace._(method, original, safeUrl, start, request);
    } catch (_) {
      // Drop the event if the redactor fails. Never fall back to raw fields.
      return null;
    }
  }

  bool captureResponseBody(int statusCode) =>
      networkLogging.enabled &&
      ((_full && networkLogging.captureBodies) ||
          (_errors &&
              networkLogging.captureErrorResponseBodies &&
              statusCode >= 400));

  void finish({
    int? statusCode,
    Map<String, String> headers = const {},
    String? responseBody,
    bool failed = false,
  }) {
    if (!_watch.isRunning) return;
    _watch.stop();
    try {
      // A request can still be in flight when logging is disabled or the
      // application's privacy policy changes.
      if (!networkLogging._allows(_url, _displayUrl) ||
          _requestHandler != networkLogging.requestHandler ||
          _responseHandler != networkLogging.responseHandler) {
        return;
      }

      final copy = maskHeaders(headers);
      final capture = statusCode != null && captureResponseBody(statusCode);
      final body = capture ? _bounded(responseBody) : null;
      final response = statusCode != null && _responseHandler != null
          ? _responseHandler(copy, body)
          : NetworkResponseData(headers: copy, body: body);
      final requestText = _full && networkLogging.captureBodies
          ? _bounded(_request.body)
          : null;
      final responseText = body == null ? null : _bounded(response.body);

      // Native network SDKs use this same info-level tag and wire format.
      final event = <String, Object>{
        'request_id': const Uuid().v4(),
        'method': _method,
        'url': _request.url,
        'start_time': _startTime,
        'duration_ms': _watch.elapsedMilliseconds,
        'timing': const <String, int>{},
        if (statusCode != null) 'status_code': statusCode,
        if (failed) 'error': 'Transport error',
        // A handler may have returned a different map, or mutated a cached
        // copy after the request started. Recheck it at the logging boundary.
        'request_headers': _requestHandler == null
            ? _request.headers
            : maskHeaders(_request.headers),
        'response_headers': _responseHandler == null
            ? response.headers
            : maskHeaders(response.headers),
        if (requestText != null) 'request_body': requestText,
        if (responseText != null) 'response_body': responseText,
      };
      final text = _encode(event);
      if (text != null) {
        FlutterBugfender.sendLog(
                level: LogLevel.info, tag: 'bf_network', text: text)
            .ignore();
      }
    } catch (_) {
      // A failing redactor or platform channel cannot change the HTTP result.
    }
  }

  static String? _encode(Map<String, Object> event) {
    // The native log size limit applies to the UTF-8 encoded JSON, including
    // escaping. Fall back to metadata instead of letting it truncate JSON.
    const limit = 32000;
    var text = jsonEncode(event);
    if (utf8.encode(text).length <= limit) return text;
    event
      ..remove('request_body')
      ..remove('response_body')
      ..['request_headers'] = const <String, String>{}
      ..['response_headers'] = const <String, String>{};
    text = jsonEncode(event);
    return utf8.encode(text).length <= limit ? text : null;
  }
}
