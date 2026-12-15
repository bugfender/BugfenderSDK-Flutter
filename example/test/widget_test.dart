import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_bugfender_example/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the network sample sends native, HTTP and Dio requests',
      (tester) async {
    const channel = MethodChannel('flutter_bugfender');
    final native = <String>[];
    final dart = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'sendInstrumentedNetworkRequest') {
        native.add(Uri.parse(call.arguments['url']).path);
        return {'status': 200};
      }
      if (call.method == 'sendLog' && call.arguments['tag'] == 'bf_network') {
        final event = jsonDecode(call.arguments['text']);
        dart.add(Uri.parse(event['url']).path);
      }
      return null;
    });

    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    expect(native, contains('/native'));
    expect(dart, unorderedEquals(['/dart-http', '/dart-dio']));

    native.clear();
    dart.clear();
    await tester.tap(find.text('Send native, Dart HTTP and Dio requests'));
    await tester.pumpAndSettle();
    expect(native, ['/native']);
    expect(dart, unorderedEquals(['/dart-http', '/dart-dio']));
    expect(find.textContaining('Native 200'), findsOneWidget);
  });
}
