// Run with a local app key on an Android emulator or iOS simulator.
// The HTTP origin lives inside the app. No external test service is needed.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bugfender/bugfender_http.dart';
import 'package:flutter_bugfender/flutter_bugfender.dart';
import 'package:http/http.dart' as http;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const key = String.fromEnvironment('BUGFENDER_APP_KEY');
  if (key.isEmpty || !(Platform.isAndroid || Platform.isIOS)) {
    throw StateError('Use a local BUGFENDER_APP_KEY on Android or iOS.');
  }
  final host = Platform.isAndroid ? '10.0.2.2' : '127.0.0.1';
  await FlutterBugfender.init(
    key,
    apiUri: Uri.parse('http://$host:3100/'),
    baseUri: Uri.parse('https://$host:3000/'),
    printToConsole: false,
    enableAndroidLogcatLogging: false,
    enableUIEventLogging: false,
    enableCrashReporting: false,
  );
  await FlutterBugfender.setForceEnabled(true);
  await FlutterBugfender.setNetworkLoggingEnabled(true);

  runApp(MaterialApp(
    home: Scaffold(
      body: Center(
        child: FutureBuilder<String>(
          future: _checkNetwork(),
          builder: (_, result) => Text(
            result.hasError
                ? 'Network check failed'
                : result.data ?? 'Checking local requests…',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  ));
}

Future<Stringد> _checkNetwork() async {
  const channel = MethodChannel('flutter_bugfender');
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final origin = 'http://127.0.0.1:${server.port}/${Platform.operatingSystem}';
  final marker = DateTime.now().microsecondsSinceEpoch.toString();
  final headers = {
    'aUtHoRiZaTiOn': 'Bearer $marker',
    'Cookie': 'probe=$marker',
    'X-Example': 'request',
  };
  var received = false;
  server.listen((request) async {
    final response = request.response;
    if (request.uri.path.endsWith('/truncated')) {
      // Send real headers and a partial body, then disconnect.
      final socket = await response.detachSocket(writeHeaders: false);
      socket.write('HTTP/1.1 200 OK\r\nContent-Length: 32\r\n\r\npartial!');
      await socket.flush();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await socket.close();
      return;
    }
    received = headers.entries
        .every((field) => request.headers.value(field.key) == field.value);
    response.headers
      ..set('X-Example', 'response')
      ..set('Set-Cookie', 'reply=$marker');
    response.write('ok');
    await response.close();
  });

  final client = BugfenderHttpClient(http.Client());
  try {
    await channel.invokeMethod('sendInstrumentedNetworkRequest',
        {'url': '$origin/native-headers', 'headers': headers});
    final response =
        await client.send(http.Request('GET', Uri.parse('$origin/truncated')));
    var bytes = 0;
    try {
      await for (final chunk in response.stream) {
        bytes += chunk.length;
      }
    } on http.ClientException {
      if (received && response.statusCode == 200 && bytes == 8) {
        await FlutterBugfender.forceSendOnce();
        return 'Native headers reached the server.\n'
            'Dart received HTTP 200, then a stream error.\n'
            'Inspect both entries in the Network tab.';
      }
    }
    throw StateError('Unexpected local HTTP result');
  } finally {
    client.close();
    await server.close(force: true);
  }
}
