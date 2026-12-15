import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_bugfender/bugfender_http.dart';
import 'package:flutter_bugfender/flutter_bugfender.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_bugfender');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final logs = <Map>[];
  final url = Uri.parse('https://api.example.test/v1/a');
  late BugfenderHttpClient client;

  setUp(() {
    client =
        BugfenderHttpClient(MockClient((_) async => http.Response('ok', 200)));
    logs.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'sendLog') logs.add(call.arguments);
      return null;
    });
  });

  tearDown(() async {
    client.close();
    await FlutterBugfender.setNetworkLoggingEnabled(false);
    await FlutterBugfender.setNetworkLoggingURLFilter();
    await FlutterBugfender.setNetworkLoggingMaxRequestsPerMinute(null);
    await FlutterBugfender.setNetworkLoggingCaptureBodies(false);
    await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(null);
    await FlutterBugfender.setNetworkLoggingResponseObfuscationHandler(null);
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
      'opt-in, wildcard filters and denylist precedence apply before redaction',
      () async {
    var calls = 0;
    await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(
        (url, headers, body) {
      calls++;
      return NetworkRequestData(url: 'https://redacted.test/', headers: {});
    });
    await client.get(url);
    await FlutterBugfender.setNetworkLoggingEnabled(true);
    await FlutterBugfender.setNetworkLoggingURLFilter(
      allowlist: [' ', ' https://*.example.test/v1/* '],
      denylist: ['*/denied/*', 'private'],
    );
    for (final path in ['/v2/a', '/v1/denied/1', '/v1/private']) {
      await client.get(url.resolve(path));
    }
    await client.get(Uri.parse('https://api.exampleXtest/v1/a'));
    await client.get(url);
    await FlutterBugfender.setNetworkLoggingEnabled(false);
    await client.get(url);
    expect(calls, 1);
    expect(jsonDecode(logs.single['text'])['url'], 'https://redacted.test/');
  });

  test(
      'matches the native network schema and never serializes userinfo or fragments',
      () async {
    await FlutterBugfender.setNetworkLoggingEnabled(true);
    final start = DateTime.now().millisecondsSinceEpoch;
    final target =
        url.replace(userInfo: 'private:private', fragment: 'private');
    await Future.wait([client.get(target), client.get(target)]);
    expect(logs, hasLength(2));
    final ids = <String>{};
    for (final log in logs) {
      expect(log['level'], LogLevel.info.index);
      expect(log['tag'], 'bf_network');
      expect(log['text'], isNot(contains('private')));
      final event = jsonDecode(log['text']);
      expect(event['url'], url.toString());
      expect(event['start_time'], greaterThanOrEqualTo(start));
      expect(event['duration_ms'], isA<int>());
      expect(event['timing'], isA<Map>());
      expect(event['request_headers'], isA<Map>());
      expect(event['response_headers'], isA<Map>());
      expect(event['request_id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
      ids.add(event['request_id']);
    }
    expect(ids, hasLength(2));
  });

  test('credentials and fragments cannot bypass a wildcard denylist', () async {
    await FlutterBugfender.setNetworkLoggingEnabled(true);
    await FlutterBugfender.setNetworkLoggingURLFilter(
        denylist: ['https://api.example.test/v1/*/private']);
    final denied = url.resolve('/v1/a/private');
    await client.get(denied.replace(userInfo: 'user:password'));
    await client.get(denied.replace(fragment: 'details'));
    expect(logs, isEmpty);
  });

  test('filtered calls leave the rate budget available', () async {
    await FlutterBugfender.setNetworkLoggingEnabled(true);
    await FlutterBugfender.setNetworkLoggingMaxRequestsPerMinute(1);
    await FlutterBugfender.setNetworkLoggingURLFilter(denylist: ['/skip']);
    await client.get(url.resolve('/skip'));
    await client.get(url);
    await client.get(url.resolve('/over'));
    expect(jsonDecode(logs.single['text'])['url'], url.toString());
    await FlutterBugfender.setNetworkLoggingMaxRequestsPerMinute(null);
    await client.get(url);
    expect(logs, hasLength(2));
  });

  test('disabling logging while in flight suppresses the event', () async {
    final reply = Completer<http.Response>();
    final waiting = BugfenderHttpClient(MockClient((_) => reply.future));
    await FlutterBugfender.setNetworkLoggingEnabled(true);
    final result = waiting.get(url);
    await FlutterBugfender.setNetworkLoggingEnabled(false);
    reply.complete(http.Response('ok', 200));
    expect((await result).body, 'ok');
    expect(logs, isEmpty);
  });

  test('throwing obfuscators fail closed and cannot break the request',
      () async {
    await FlutterBugfender.setNetworkLoggingEnabled(true);
    await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(
        (_, __, ___) => throw StateError('private'));
    expect((await client.get(url.replace(query: 'key=private'))).body, 'ok');
    await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(null);
    await FlutterBugfender.setNetworkLoggingResponseObfuscationHandler(
        (_, __) => throw StateError('private'));
    expect((await client.get(url)).body, 'ok');
    expect(logs, isEmpty);
  });

  test('a platform log failure leaves the response intact', () async {
    await FlutterBugfender.setNetworkLoggingEnabled(true);
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'sendLog') {
        throw PlatformException(code: 'unavailable');
      }
      return null;
    });
    expect((await client.get(url)).body, 'ok');
  });

  test('obfuscators cannot reintroduce cached sensitive headers', () async {
    const requestHeaders = {'AuThOrIzAtIoN': 'private', 'x-id': 'request'};
    const responseHeaders = {'SeT-CoOkIe': 'private', 'x-id': 'response'};
    await FlutterBugfender.setNetworkLoggingEnabled(true);
    await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(
        (url, _, __) => NetworkRequestData(url: url, headers: requestHeaders));
    await FlutterBugfender.setNetworkLoggingResponseObfuscationHandler(
        (_, __) => const NetworkResponseData(headers: responseHeaders));
    expect((await client.get(url)).body, 'ok');
    final event = jsonDecode(logs.single['text']);
    expect(event['request_headers']['x-id'], 'request');
    expect(event['response_headers']['x-id'], 'response');
    expect(logs.single['text'], isNot(contains('private')));
  });

  test('native callbacks omit raw fields on failure or late delivery',
      () async {
    Future<dynamic> invoke(String method) async {
      final message = channel.codec.encodeMethodCall(MethodCall(method, {
        'url': 'https://example.test/?secret=private',
        'headers': {'x-id': 'private'},
        'body': 'private',
      }));
      final reply =
          await messenger.handlePlatformMessage(channel.name, message, null);
      return channel.codec.decodeEnvelope(reply!);
    }

    await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(
        (_, __, ___) => throw StateError('private'));
    await FlutterBugfender.setNetworkLoggingResponseObfuscationHandler(
        (headers, _) => NetworkResponseData(headers: headers..clear()));
    expect(await invoke('obfuscateNetworkRequest'), isNull);
    expect(await invoke('obfuscateNetworkResponse'),
        {'headers': {}, 'body': null});
    // Neither native callback may put a cached value from another request
    // or the other direction of the exchange back into a sensitive header.
    await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(
        (_, __, ___) => const NetworkRequestData(
            url: 'https://example.test/',
            headers: {'aUtHoRiZaTiOn': 'private', 'x-record': 'safe'}));
    await FlutterBugfender.setNetworkLoggingResponseObfuscationHandler(
        (_, __) => const NetworkResponseData(
            headers: {'SeT-CoOkIe': 'private', 'x-record': 'safe'},
            body: 'sanitized'));
    expect(await invoke('obfuscateNetworkRequest'), {
      'url': 'https://example.test/',
      'headers': {'aUtHoRiZaTiOn': '[redacted]', 'x-record': 'safe'},
      'body': null,
    });
    expect(await invoke('obfuscateNetworkResponse'), {
      'headers': {'SeT-CoOkIe': '[redacted]', 'x-record': 'safe'},
      'body': 'sanitized',
    });
    await FlutterBugfender.setNetworkLoggingResponseObfuscationHandler(null);
    expect(await invoke('obfuscateNetworkResponse'), isNull);
  });

  test('oversized UTF-8 bodies and headers never produce partial JSON',
      () async {
    await FlutterBugfender.setNetworkLoggingEnabled(true);
    await FlutterBugfender.setNetworkLoggingCaptureBodies(true);
    final text = 'é' * 3000;
    final large = BugfenderHttpClient(MockClient((_) async => http.Response(
        text, 200,
        headers: {'content-type': 'text/plain; charset=utf-8'})));
    expect((await large.post(url, body: text)).body, text);
    final event = jsonDecode(logs.single['text']);
    expect(event['request_body'], isNull);
    expect(event['response_body'], isNull);
    await large.get(url, headers: {'x-large': 'a' * 34000});
    final last = logs.last['text'] as String;
    expect(utf8.encode(last).length, lessThanOrEqualTo(32000));
    expect(jsonDecode(last)['status_code'], 200);
  });
}
