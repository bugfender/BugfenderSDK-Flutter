import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bugfender/bugfender_dio.dart';
import 'package:flutter_bugfender/bugfender_http.dart';
import 'package:flutter_bugfender/flutter_bugfender.dart';
import 'package:http/http.dart' as http;

const _sampleOrigin = String.fromEnvironment(
  'BUGFENDER_NETWORK_ORIGIN',
  defaultValue: 'https://example.com',
);
const _channel = MethodChannel('flutter_bugfender');
const _stallUrl = String.fromEnvironment('BUGFENDER_STALL_URL');
const _stallAppKey = String.fromEnvironment('BUGFENDER_STALL_APP_KEY');
const _stallMarker = String.fromEnvironment('BUGFENDER_STALL_MARKER');
const _autoStartStall = bool.fromEnvironment('BUGFENDER_STALL_AUTO_START');

/// Set to `false` for production so [apiUri]/[baseUri] are omitted and the SDK
/// uses its default (production) hosts.
const _useLocalBugfender = true;

/// Replace with your Bugfender app key (from the Bugfender dashboard).
const _bugfenderAppKey = 'iCxlNvC8sWYH1gm0QR1bW0EIHDUylKPg';

/// Local/dev only: host for a Bugfender stack running on your machine.
/// - Android emulator: use `10.0.2.2` (loopback to the host).
/// - Physical device / iOS simulator: replace with your machine's LAN IP
///   (e.g. `192.168.70.107`).
/// Unused when [_useLocalBugfender] is `false`.
String get _bugfenderHost => Platform.isAndroid
    ? '10.0.2.2'
    : const String.fromEnvironment('BUGFENDER_HOST',
        defaultValue: '192.168.70.107');

Future<Map<Object?, Object?>> _sendInstrumentedRequest({
  required String url,
  String method = 'GET',
  String? body,
  Map<String, String>? headers,
}) async {
  final result = await _channel.invokeMethod<dynamic>(
    'sendInstrumentedNetworkRequest',
    <String, dynamic>{
      'url': url,
      'method': method,
      if (body != null) 'body': body,
      if (headers != null) 'headers': headers,
    },
  );
  if (result is Map) {
    return Map<Object?, Object?>.from(result);
  }
  return <Object?, Object?>{'status': result};
}

void main() {
  FlutterBugfender.handleUncaughtErrors(() async {
    if (_stallUrl.isNotEmpty) {
      await FlutterBugfender.init(
        _stallAppKey,
        apiUri: Uri.parse(_stallUrl),
        enableUIEventLogging: false,
        enableCrashReporting: false,
        version: '5.1.1',
        build: 'stall-test',
      );
      await FlutterBugfender.setForceEnabled(true);
      runApp(const _UploadStallApp());
      return;
    }
    // Local: pass apiUri/baseUri pointing at your machine.
    // Production: set [_useLocalBugfender] to false (omit overrides → SDK defaults).
    await FlutterBugfender.init(
      const String.fromEnvironment('BUGFENDER_APP_KEY',
          defaultValue: _bugfenderAppKey),
      apiUri:
          _useLocalBugfender ? Uri.parse('http://$_bugfenderHost:3100/') : null,
      baseUri: _useLocalBugfender
          ? Uri.parse('https://$_bugfenderHost:3000/')
          : null,
      printToConsole: false,
      enableCrashReporting: true,
      enableAndroidLogcatLogging: false,
      version: "1.0",
      build: "555",
    );

    FlutterBugfender.log("hello world!");
    runApp(const MyApp());
  });
}

class MyApp extends StatefulWidget {
  const MyApp({Key? key}) : super(key: key);

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  String _message = 'Bugfender not started';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      initPlatformState();
    });
  }

  Future<void> initPlatformState() async {
    try {
      await FlutterBugfender.setNetworkLoggingEnabled(true);
      await _resetNetworkSettings();
      try {
        await _runNetworkLoggingSuite();
      } finally {
        await _resetNetworkSettings();
      }
      await FlutterBugfender.forceSendOnce();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _message = 'Network suite failed';
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _message = "Network suite finished — check bf_network / Network tab";
    });
  }

  Future<void> _resetNetworkSettings() async {
    await FlutterBugfender.setNetworkLoggingCaptureBodies(false);
    await FlutterBugfender.setNetworkLoggingCaptureErrorResponseBodies(false);
    await FlutterBugfender.setNetworkLoggingURLFilter();
    await FlutterBugfender.setNetworkLoggingMaxRequestsPerMinute(null);
    await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(null);
    await FlutterBugfender.setNetworkLoggingResponseObfuscationHandler(null);
  }

  Future<void> _runNetworkLoggingSuite() async {
    // 1) Start with metadata only for all three transports.
    final buffer = StringBuffer()..writeln(await _sampleRequests());

    // Opt into bodies for the redaction tests below.
    await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(
      (url, headers, body) {
        final safeHeaders = Map<String, String>.from(headers);
        safeHeaders
            .removeWhere((key, _) => key.toLowerCase() == 'authorization');
        final safeBody = body?.replaceAll(
          RegExp(r'"password"\s*:\s*"[^"]*"'),
          '"password":"***REDACTED***"',
        );
        return NetworkRequestData(
          url: url,
          headers: safeHeaders,
          body: safeBody,
        );
      },
    );
    await FlutterBugfender.setNetworkLoggingResponseObfuscationHandler(
      (headers, body) {
        final safeHeaders = Map<String, String>.from(headers);
        safeHeaders.removeWhere((key, _) => key.toLowerCase() == 'set-cookie');
        return NetworkResponseData(headers: safeHeaders, body: body);
      },
    );

    // 2) Captured + obfuscated POST
    await FlutterBugfender.setNetworkLoggingCaptureBodies(true);
    final obfuscated = await _sendInstrumentedRequest(
      url: '$_sampleOrigin/login',
      method: 'POST',
      body: '{"user":"sirAlif","password":"super-secret"}',
      headers: const {'Authorization': 'Bearer secret-token'},
    );
    buffer.writeln(
      'obfuscated POST status=${obfuscated['status']}',
    );

    // 3) Denylist should skip capture
    await FlutterBugfender.setNetworkLoggingURLFilter(
      denylist: const ['*/denied/*'],
    );
    final denied = await _sendInstrumentedRequest(
      url: '$_sampleOrigin/denied/secret',
    );
    buffer.writeln(
      'denylist status=${denied['status']}',
    );

    // 4) Allowlist should only capture matching URLs
    await FlutterBugfender.setNetworkLoggingURLFilter(
      allowlist: const ['$_sampleOrigin/allowed/*'],
      denylist: null,
    );
    final allowedMiss = await _sendInstrumentedRequest(
      url: '$_sampleOrigin/other',
    );
    final allowedHit = await _sendInstrumentedRequest(
      url: '$_sampleOrigin/allowed/item',
    );
    buffer.writeln(
      'allow miss status=${allowedMiss['status']} hit status=${allowedHit['status']}',
    );

    // 5) Error-body-only mode
    await FlutterBugfender.setNetworkLoggingURLFilter(
      allowlist: null,
      denylist: null,
    );
    await FlutterBugfender.setNetworkLoggingCaptureBodies(false);
    await FlutterBugfender.setNetworkLoggingCaptureErrorResponseBodies(true);
    final errorBody = await _sendInstrumentedRequest(
      url: '$_sampleOrigin/not-found-bf-test',
    );
    buffer.writeln(
      'error-body mode status=${errorBody['status']}',
    );

    // 6) Rate limit: only first request in the minute should capture after limit=1
    await FlutterBugfender.setNetworkLoggingCaptureBodies(true);
    await FlutterBugfender.setNetworkLoggingMaxRequestsPerMinute(1);
    final rate1 = await _sendInstrumentedRequest(
      url: '$_sampleOrigin/rate-1',
    );
    final rate2 = await _sendInstrumentedRequest(
      url: '$_sampleOrigin/rate-2',
    );
    buffer.writeln(
      'rate1 status=${rate1['status']} rate2 status=${rate2['status']}',
    );

    FlutterBugfender.log('network-suite: ${buffer.toString().trim()}');
    debugPrint(buffer.toString());
  }

  Future<void> getUserFeedback() async {
    await FlutterBugfender.getUserFeedback();
  }

  void generateException() {
    var _ = 100 ~/ 0;
  }

  void generateError() {
    throw Error();
  }

  // The paths make each transport identifiable in the Network tab.
  Future<String> _sampleRequests() async {
    final client = BugfenderHttpClient(http.Client());
    final dio = Dio()..interceptors.add(BugfenderDioInterceptor());
    try {
      final results = await Future.wait([
        _status('Native', () async {
          final result =
              await _sendInstrumentedRequest(url: '$_sampleOrigin/native');
          return result['status'];
        }),
        _status('Dart HTTP', () async {
          final response =
              await client.get(Uri.parse('$_sampleOrigin/dart-http'));
          return response.statusCode;
        }),
        _status('Dio', () async {
          final response = await dio.get('$_sampleOrigin/dart-dio');
          return response.statusCode;
        }),
      ]);
      return results.join(' · ');
    } finally {
      client.close();
      dio.close();
    }
  }

  Future<String> _status(String name, Future<Object?> Function() send) async {
    try {
      return '$name ${await send()}';
    } on DioException catch (error) {
      // Dio rejects non-2xx statuses by default.
      return "$name ${error.response?.statusCode ?? 'failed'}";
    } catch (_) {
      return '$name failed';
    }
  }

  Future<void> sendTestNetworkRequest() async {
    final message = await _sampleRequests();
    await FlutterBugfender.forceSendOnce();
    if (mounted) setState(() => _message = message);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          title: const Text('Bugfender Plugin example app'),
        ),
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text('$_message\n'),
              ElevatedButton(
                onPressed: getUserFeedback,
                child: const Text('Show Feedback Screen'),
              ),
              ElevatedButton(
                onPressed: sendTestNetworkRequest,
                child: const Text('Send native, Dart HTTP and Dio requests'),
              ),
              ElevatedButton(
                onPressed: () async {
                  setState(() => _message = 'Running network suite...');
                  await initPlatformState();
                },
                child: const Text('Re-run network suite'),
              ),
              ElevatedButton(
                onPressed: generateException,
                child: const Text('Generate exception'),
              ),
              ElevatedButton(
                onPressed: generateError,
                child: const Text('Generate error'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UploadStallApp extends StatefulWidget {
  const _UploadStallApp();

  @override
  State<_UploadStallApp> createState() => _UploadStallAppState();
}

class _UploadStallAppState extends State<_UploadStallApp> {
  bool _started = false;

  @override
  void initState() {
    super.initState();
    if (_autoStartStall) {
      Future<void>.delayed(const Duration(seconds: 5), () async {
        if (mounted && !_started) await _start();
      });
    }
  }

  Future<void> _start() async {
    setState(() => _started = true);
    final padding = 'a' * 1900;
    for (var index = 0; index < 70; index++) {
      await FlutterBugfender.log('$_stallMarker $index $padding');
    }
    await FlutterBugfender.forceSendOnce();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: _started ? null : _start,
              child: Text(
                _started ? 'Test logs queued' : 'Start upload stall test',
              ),
            ),
          ),
        ),
      );
}
