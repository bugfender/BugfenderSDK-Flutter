import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_bugfender/bugfender_http.dart';
import 'package:flutter_bugfender/flutter_bugfender.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _Transport extends http.BaseClient {
  late http.StreamedResponse Function(http.BaseRequest) reply;
  late List<int> upload;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    upload = await request.finalize().toBytes();
    return reply(request);
  }

  @override
  void close() => closed = true;
}

class _Redirect extends http.StreamedResponse
    implements http.BaseResponseWithUrl {
  @override
  final url = Uri.parse('https://example.test/redirect');

  _Redirect(http.BaseRequest request, List<int> body)
      : super(
          Stream.fromIterable([body.sublist(0, 4), body.sublist(4)]),
          307,
          request: request,
          headers: {'x-reply': 'private'},
          contentLength: body.length,
          isRedirect: true,
          persistentConnection: false,
          reasonPhrase: 'Temporary Redirect',
        );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_bugfender');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final events = <Map<String, dynamic>>[];
  final url = Uri.parse('https://example.test/path');
  late _Transport transport;
  late BugfenderHttpClient client;

  setUp(() async {
    events.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'sendLog' && call.arguments['tag'] == 'bf_network') {
        events.add(jsonDecode(call.arguments['text']));
      }
      return null;
    });
    await FlutterBugfender.setNetworkLoggingEnabled(true);
    transport = _Transport();
    client = BugfenderHttpClient(transport);
  });

  tearDown(() async {
    await FlutterBugfender.setNetworkLoggingEnabled(false);
    await FlutterBugfender.setNetworkLoggingCaptureBodies(false);
    await FlutterBugfender.setNetworkLoggingCaptureErrorResponseBodies(false);
    await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(null);
    await FlutterBugfender.setNetworkLoggingResponseObfuscationHandler(null);
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('delegates send and close, records metadata only when the stream ends',
      () async {
    final request = http.Request('PUT', url)
      ..headers['AuThOrIzAtIoN'] = 'private token'
      ..body = 'private input';
    final source = StreamController<List<int>>(sync: true);
    final original = http.StreamedResponse(source.stream, 201,
        request: request,
        headers: {'Set-Cookie': 'private cookie', 'x-id': '42'});
    transport.reply = (sent) {
      expect(sent, same(request));
      return original;
    };
    final response = await client.send(request);
    expect(response.request, same(request));
    expect(response.headers, original.headers);
    expect(response.statusCode, 201);
    expect(source.hasListener, isFalse);
    expect(utf8.decode(transport.upload), 'private input');
    expect(events, isEmpty);
    final pending = Stopwatch()..start();
    final reply = response.stream.bytesToString();
    source.add(utf8.encode('private reply'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(events, isEmpty);
    final waited = pending.elapsedMilliseconds;
    await source.close();
    expect(await reply, 'private reply');
    final event = events.single;
    expect(event['url'], url.toString());
    expect(event['method'], 'PUT');
    expect(event['status_code'], 201);
    expect(event['duration_ms'], greaterThanOrEqualTo(waited));
    expect(event['response_headers']['x-id'], '42');
    expect(event['request_body'], isNull);
    expect(event['response_body'], isNull);
    expect(jsonEncode(event), isNot(contains('private')));
    client.close();
    expect(transport.closed, isTrue);
  });

  test('does not listen to or report an unconsumed response', () async {
    var listened = false;
    final stream = Stream<List<int>>.multi((out) {
      listened = true;
      out.add([1]);
      out.close();
    });
    transport.reply =
        (_) => http.StreamedResponse(stream, 200, contentLength: 1);
    await client.send(http.Request('GET', url));
    await Future<void>.delayed(Duration.zero);
    expect(listened, isFalse);
    expect(events, isEmpty);
  });

  test('known empty responses log once without requiring a listener', () async {
    var count = 0;
    for (final (method, status, length) in [
      ('GET', 200, 0),
      ('HEAD', 200, 42),
      ('GET', 204, null),
      ('GET', 304, null),
    ]) {
      transport.reply = (_) => http.StreamedResponse(
          const Stream.empty(), status,
          contentLength: length);
      final response = await client.send(http.Request(method, url));
      count++;
      expect(events, hasLength(count));
      expect(events.last['status_code'], status);
      await response.stream.drain<void>();
      expect(events, hasLength(count));
    }
  });

  test('full capture preserves redirect fields and redacts only log copies',
      () async {
    await FlutterBugfender.setNetworkLoggingCaptureBodies(true);
    await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(
      (uri, headers, body) => NetworkRequestData(
        url: uri.split('?').first,
        headers: headers..remove('x-request'),
        body: body?.replaceAll('private', 'clean'),
      ),
    );
    await FlutterBugfender.setNetworkLoggingResponseObfuscationHandler(
      (headers, body) => NetworkResponseData(
        headers: headers..remove('x-reply'),
        body: body?.replaceAll('café', 'clean'),
      ),
    );
    final request = http.Request('POST', url.replace(query: 'key=private'))
      ..headers['x-request'] = 'private'
      ..body = 'private input';
    final original = _Redirect(request, utf8.encode('café'));
    transport.reply = (_) => original;
    final response = await client.send(request);

    expect(response.request, same(request));
    expect((response as http.BaseResponseWithUrl).url, original.url);
    expect(response.statusCode, 307);
    expect(response.contentLength, original.contentLength);
    expect(response.isRedirect, isTrue);
    expect(response.persistentConnection, isFalse);
    expect(response.reasonPhrase, original.reasonPhrase);
    expect(response.headers['x-reply'], 'private');
    expect(request.headers['x-request'], 'private');
    expect(request.url.query, 'key=private');
    expect(utf8.decode(transport.upload), 'private input');
    expect(await response.stream.bytesToString(), 'café');
    final event = events.single;
    expect(event['url'], url.toString());
    expect(event['request_body'], 'clean input');
    expect(event['response_body'], 'clean');
    expect(jsonEncode(event), isNot(contains('private')));
  });

  for (final capture in [false, true]) {
    test('preserves uploads, pause and cancel with captureBodies=$capture',
        () async {
      await FlutterBugfender.setNetworkLoggingCaptureBodies(capture);
      final request = http.StreamedRequest('POST', url)..sink.add([1, 2]);
      unawaited(request.sink.close());
      final source = StreamController<List<int>>(sync: true);
      transport.reply = (_) => http.StreamedResponse(source.stream, 200);
      final response = await client.send(request);
      expect(transport.upload, [1, 2]);
      expect(source.hasListener, isFalse);
      final chunks = <List<int>>[];
      final subscription = response.stream.listen(chunks.add);
      subscription.pause();
      expect(source.isPaused, isTrue);
      subscription.resume();
      expect(source.isPaused, isFalse);
      final chunk = utf8.encode('partial');
      source.add(chunk);
      expect(chunks.single, same(chunk));
      expect(events, isEmpty);
      await subscription.cancel();
      expect(source.hasListener, isFalse);
      await source.close();
      expect(events.single['request_body'], isNull);
      expect(events.single['response_body'], isNull);
    });
  }

  test('rethrows send failures without logging the exception', () async {
    final failure = http.ClientException('private cause', url);
    transport.reply = (_) => throw failure;
    await expectLater(client.get(url), throwsA(same(failure)));
    expect(events.single['error'], 'Transport error');
    expect(events.single['status_code'], isNull);
    expect(jsonEncode(events), isNot(contains('private')));
  });

  for (final (mode, capture, type, length, chunkSize) in [
    ('metadata', false, 'text/plain', null, 1),
    ('text', true, 'text/plain', null, 1),
    ('binary', true, 'application/octet-stream', null, 1),
    ('known large body', true, 'text/plain', 8192, 1),
    ('unknown length exceeding limit', true, 'text/plain', null, 4097),
  ]) {
    test('$mode forwards a late stream error and logs one failure', () async {
      await FlutterBugfender.setNetworkLoggingCaptureBodies(capture);
      final source = StreamController<List<int>>(sync: true);
      transport.reply = (_) => http.StreamedResponse(source.stream, 206,
              contentLength: length,
              headers: {
                'Content-Type': type,
                'x-id': '42',
                'Set-Cookie': 'private'
              });
      final response = await client.send(http.Request('GET', url));
      expect(source.hasListener, isFalse);
      expect(events, isEmpty);
      final failure = StateError('private cause');
      final stack = StackTrace.current;
      final chunks = <List<int>>[];
      response.stream.listen(chunks.add,
          onError: expectAsync2((Object error, StackTrace trace) {
        expect(error, same(failure));
        expect(trace, same(stack));
      }));
      final chunk = List.filled(chunkSize, 65);
      source.add(chunk);
      expect(chunks.single, same(chunk));
      expect(events, isEmpty);
      source.addError(failure, stack);
      source.add([2]);
      await source.close();
      expect(chunks, hasLength(2));
      expect(chunks.last, [2]);
      expect(events.single['error'], 'Transport error');
      expect(events.single['status_code'], 206);
      expect(events.single['response_headers']['x-id'], '42');
      expect(events.single['response_body'], isNull);
      expect(jsonEncode(events), isNot(contains('private')));
    });
  }

  test('error-only mode captures just the rejected response body', () async {
    await FlutterBugfender.setNetworkLoggingCaptureErrorResponseBodies(true);
    for (final status in [200, 400]) {
      transport.reply = (_) =>
          http.StreamedResponse(Stream.value(utf8.encode('reply')), status);
      final response = await client.post(url, body: 'private');
      expect(response.body, 'reply');
      expect(events.last['request_body'], isNull);
      expect(events.last['response_body'], status == 400 ? 'reply' : isNull);
    }
    expect(events, hasLength(2));
  });
}
