import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bugfender/bugfender_dio.dart';
import 'package:flutter_bugfender/flutter_bugfender.dart';
import 'package:flutter_test/flutter_test.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply);

  final Future<ResponseBody> Function(RequestOptions) reply;
  final uploaded = <int>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.forEach(uploaded.addAll);
    return reply(options);
  }

  @override
  void close({bool force = false}) {}
}

class _Payload {
  int conversions = 0;

  String toJson() {
    conversions++;
    return 'private';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_bugfender');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final events = <Map<String, dynamic>>[];
  late Dio dio;

  setUp(() async {
    events.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'sendLog' && call.arguments['tag'] == 'bf_network') {
        events.add(jsonDecode(call.arguments['text']));
      }
      return null;
    });
    await FlutterBugfender.setNetworkLoggingEnabled(true);
    dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
      ..interceptors.add(BugfenderDioInterceptor());
  });

  tearDown(() async {
    dio.close();
    await FlutterBugfender.setNetworkLoggingEnabled(false);
    await FlutterBugfender.setNetworkLoggingCaptureBodies(false);
    await FlutterBugfender.setNetworkLoggingCaptureErrorResponseBodies(false);
    await FlutterBugfender.setNetworkLoggingURLFilter();
    await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(null);
    await FlutterBugfender.setNetworkLoggingResponseObfuscationHandler(null);
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('uses the existing adapter and logs metadata once by default', () async {
    final adapter = _Adapter((options) async => ResponseBody.fromString(
          'private reply',
          201,
          headers: {
            'set-cookie': ['private cookie']
          },
        ));
    dio.httpClientAdapter = adapter;
    final response = await dio.post<String>(
      '/items',
      data: 'private upload',
      queryParameters: {'page': 2},
      options: Options(
        extra: {'caller': true},
        headers: {'Authorization': 'private token'},
      ),
    );

    expect(utf8.decode(adapter.uploaded), 'private upload');
    expect(response.data, 'private reply');
    expect(response.requestOptions.extra, {'caller': true});
    expect(response.headers.value('set-cookie'), 'private cookie');
    expect(response.requestOptions.headers['Authorization'], 'private token');
    final event = events.single;
    expect(event['url'], 'https://example.test/items?page=2');
    expect(event['method'], 'POST');
    expect(event['status_code'], 201);
    expect(event['duration_ms'], greaterThanOrEqualTo(0));
    expect(event['request_body'], isNull);
    expect(event['response_body'], isNull);
    expect(jsonEncode(event), isNot(contains('private')));
  });

  test('respects disabled capture and URL filters', () async {
    dio.httpClientAdapter =
        _Adapter((_) async => ResponseBody.fromString('', 200));
    await FlutterBugfender.setNetworkLoggingEnabled(false);
    await dio.get('/disabled');
    await FlutterBugfender.setNetworkLoggingEnabled(true);
    await FlutterBugfender.setNetworkLoggingURLFilter(
      allowlist: ['/api/'],
      denylist: ['/private'],
    );
    await dio.get('/other');
    await dio.get('/api/private');
    await dio.get('/api/public');
    expect(events.single['url'], 'https://example.test/api/public');
  });

  test('applies obfuscation only to copies of JSON requests and responses',
      () async {
    await FlutterBugfender.setNetworkLoggingCaptureBodies(true);
    await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(
      (url, headers, body) => NetworkRequestData(
        url: url.split('?').first,
        headers: headers..clear(),
        body: body?.replaceAll('private', 'clean'),
      ),
    );
    await FlutterBugfender.setNetworkLoggingResponseObfuscationHandler(
      (headers, body) => NetworkResponseData(
        headers: headers..clear(),
        body: body?.replaceAll('private', 'clean'),
      ),
    );
    final adapter = _Adapter((_) async => ResponseBody.fromString(
          '{"result":"private"}',
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
            'x-test': ['private'],
          },
        ));
    dio.httpClientAdapter = adapter;
    final response = await dio.post(
      '/submit?key=private',
      data: {'value': 'private'},
      options: Options(headers: {'x-test': 'private'}),
    );

    expect(response.requestOptions.uri.query, 'key=private');
    expect(response.requestOptions.headers['x-test'], 'private');
    expect(jsonDecode(utf8.decode(adapter.uploaded)), {'value': 'private'});
    expect(response.data, {'result': 'private'});
    expect(response.headers.value('x-test'), 'private');
    final event = events.single;
    expect(event['url'], 'https://example.test/submit');
    expect(jsonDecode(event['request_body']), {'value': 'clean'});
    expect(jsonDecode(event['response_body']), {'result': 'clean'});
    expect(jsonEncode(event), isNot(contains('private')));
  });

  test('retains a rejected HTTP response and captures only its error body',
      () async {
    await FlutterBugfender.setNetworkLoggingCaptureErrorResponseBodies(true);
    dio.httpClientAdapter =
        _Adapter((_) async => ResponseBody.fromString('invalid', 422));
    await expectLater(
      dio.post('/items', data: 'private upload'),
      throwsA(isA<DioException>()
          .having((e) => e.type, 'type', DioExceptionType.badResponse)
          .having((e) => e.response?.data, 'reply', 'invalid')),
    );
    final event = events.single;
    expect(event['status_code'], 422);
    expect(event['error'], isNull);
    expect(event['request_body'], isNull);
    expect(event['response_body'], 'invalid');
  });

  test('forwards the original transport failure without logging its text',
      () async {
    late DioException failure;
    dio.httpClientAdapter = _Adapter((options) async {
      failure = DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
        message: 'private exception message',
        error: StateError('private cause'),
      );
      throw failure;
    });
    try {
      await dio.get('/failure');
      fail('Expected a DioException');
    } on DioException catch (error) {
      expect(error, same(failure));
    }
    final event = events.single;
    expect(event['error'], 'Transport error');
    expect(event['status_code'], isNull);
    expect(jsonEncode(event), isNot(contains('private')));
  });

  test('never consumes upload or response streams, even in full mode',
      () async {
    await FlutterBugfender.setNetworkLoggingCaptureBodies(true);
    final adapter = _Adapter((_) async => ResponseBody(
          Stream.value(Uint8List.fromList([3, 4])),
          200,
        ));
    dio.httpClientAdapter = adapter;
    final response = await dio.post<ResponseBody>(
      '/stream',
      data: Stream.value(Uint8List.fromList([1, 2])),
      options: Options(
        contentType: 'application/octet-stream',
        responseType: ResponseType.stream,
      ),
    );
    expect(adapter.uploaded, [1, 2]);
    expect(await response.data!.stream.single, [3, 4]);
    expect(events.single['request_body'], isNull);
    expect(events.single['response_body'], isNull);
  });

  test('skips application serializers and oversized JSON in full mode',
      () async {
    await FlutterBugfender.setNetworkLoggingCaptureBodies(true);
    final payload = _Payload();
    final data = {'value': 'x' * 8192};
    dio.httpClientAdapter = _Adapter((_) async => ResponseBody.fromString(
          jsonEncode(data),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        ));
    final response = await dio.post('/json', data: {'value': payload});
    expect(payload.conversions, 1);
    expect(response.data, data);
    expect(events.single['request_body'], isNull);
    expect(events.single['response_body'], isNull);
  });
}
