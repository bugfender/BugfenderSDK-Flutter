# flutter_bugfender

A Bugfender Wrapper plugin (implementing native code) for Flutter Projects.

**Note:** This plugin was provided by the community, hence it is published "AS IS", our support might not always be able to help you.

## Using the package

Add `flutter_bugfender` to `dependencies` in `pubspec.yaml`.

```
dependencies:
  flutter:
    sdk: flutter
  flutter_bugfender: ^5.1.1
```

Then run `flutter pub get` (or ‘Packages Get’ in IntelliJ) to download the package.

Import the SDK in `lib/main.dart`.

```dart
import 'package:flutter_bugfender/flutter_bugfender.dart';
```

Initialize Bugfender before calling `runApp`.

```dart
void main() {
  FlutterBugfender.handleUncaughtErrors(() async {
    await FlutterBugfender.init("YOUR_APP_KEY",
        enableCrashReporting: true, // these are optional, but recommended
        enableUIEventLogging: true,
        enableAndroidLogcatLogging: true);
    FlutterBugfender.log("hello world!");

    runApp(MyApp());
  });
}
```

## Network logging

After `FlutterBugfender.init`, enable network logging before sending requests. It defaults to off.

```dart
await FlutterBugfender.setNetworkLoggingEnabled(true);
```

The Network tab uses structured logs tagged `bf_network`. Coverage depends on the transport a request actually uses.

| Platform | What the SDK can capture |
| --- | --- |
| iOS | Eligible native `URLSession` requests, including those made by plugins. |
| Android | Native OkHttp clients with the Bugfender interceptor or Ktor clients with the Bugfender plugin. See the [Android setup](https://docs.bugfender.com/docs/platforms/android/java). |
| Web | Browser `fetch` and `XMLHttpRequest` traffic. |

On iOS and Android the default `package:http` and Dio transports use `HttpClient` from `dart:io`, which bypasses those native hooks. To capture Dart requests, add the integration for the client you use. Each integration keeps your existing transport. If a custom transport already sends requests through an instrumented native client, choose one capture layer to avoid duplicate entries.

The Dart integrations below are new since 5.1.1. To try them from this checkout, use a local path dependency as shown in the [example pubspec](example/pubspec.yaml).

### package:http

Add `http` to your app’s dependencies. Wrap your client once and use that instance for requests. Top-level calls such as `http.get(...)` bypass the wrapper.

```dart
import 'package:flutter_bugfender/bugfender_http.dart';
import 'package:http/http.dart' as http;

final existingClient = http.Client();
final client = BugfenderHttpClient(existingClient);

Future<http.Response> loadItems() =>
    client.get(Uri.https('example.com', '/items'));
```

Call `client.close()` when you finish using the client. This also closes the wrapped client.

When using `send()`, consume the response stream or cancel its subscription. The wrapper only listens when you do, and forwards pauses, cancellation, errors and stack traces. It records one entry at the end of the stream, on the first stream error, or on cancellation. A connection failure after headers keeps the HTTP status and adds `Transport error`. Cancellation records the status without a partial body. Duration includes time spent waiting for the caller to read the response.

Known empty responses (such as `HEAD`, 204 or zero content length) and protocol upgrades are recorded at headers. Other unread streams have no entry, and long-lived streams remain pending until they finish, fail or are cancelled.

### Dio

Add `dio` to your app’s dependencies. Register the interceptor once on your Dio instance, after interceptors that change the request.

```dart
import 'package:dio/dio.dart';
import 'package:flutter_bugfender/bugfender_dio.dart';

void configureNetworkLogging(Dio dio) {
  dio.interceptors.add(BugfenderDioInterceptor());
}
```

### Capture and privacy

Dart entries include method, URL, status when available, duration, start time, a request ID and headers. HTTP error statuses are recorded even when Dio rejects them. Transport failures use the fixed message `Transport error`. The caller receives the original response or exception.

The Dart adapters strip URL credentials and fragments and mask `Authorization`, `Proxy-Authorization`, `Cookie`, `Set-Cookie`, `X-Api-Key` and `X-Auth-Token` case-insensitively. **URLs can still contain sensitive paths or query parameters.** Configure filters and obfuscation before sending requests. For example, this configuration removes query strings, a custom header and both bodies from Dart logs.

```dart
await FlutterBugfender.setNetworkLoggingURLFilter(
  allowlist: ['https://api.example.com/*'],
  denylist: ['/login', '/payments/'],
);
await FlutterBugfender.setNetworkLoggingRequestObfuscationHandler(
  (url, headers, body) {
    headers.removeWhere((name, _) => name.toLowerCase() == 'x-account');
    return NetworkRequestData(url: url.split('?').first, headers: headers);
  },
);
await FlutterBugfender.setNetworkLoggingResponseObfuscationHandler(
  (headers, body) => NetworkResponseData(headers: headers),
);
```

- Filters match the original URL. The Dart denylist also checks the URL without credentials or fragments. Plain patterns match substrings. Patterns containing `*` match the whole URL, with `*` standing for any sequence of characters. A denylist match wins. Dart obfuscators receive copies. If one throws, the Dart event is dropped.
- Flutter masks the sensitive header names listed above again in the maps returned by your obfuscators, including replies to native callbacks. This protects against accidentally returning cached credentials. Removed headers stay removed.
- Bodies are off by default. To include them, return sanitized bodies from the handlers and call `setNetworkLoggingCaptureBodies(true)`. For only HTTP error responses, leave full capture off and call `setNetworkLoggingCaptureErrorResponseBodies(true)` (status 400 or higher).
- Dart capture skips streamed uploads, multipart files and bodies over 4,096 UTF-8 bytes. Dio captures strings and JSON values and leaves streams untouched. The HTTP wrapper buffers no body in metadata mode. With body capture enabled it observes eligible text responses as you read them and discards incomplete or oversized bodies.
- `setNetworkLoggingMaxRequestsPerMinute` applies to both Dart integrations together in the current isolate. The native SDK maintains a separate counter and controls redaction of native traffic.

**Native Android privacy warning.** Bugfender Android 4.1.0 can log unmasked authentication and cookie headers in native OkHttp metadata. Its request obfuscator runs only in full body mode. Until your app uses a patched Android core, exclude sensitive native URLs with `setNetworkLoggingURLFilter`. Both Dart integrations mask sensitive headers independently. The [local example check](example/README.md#local-network-check) lets you verify a patched core without changing the package dependency.

The [example](example/lib/main.dart) sends requests to `/native`, `/dart-http` and `/dart-dio` on startup and from the network button. Look for each path in the Network tab. To test against your own HTTP server, set `--dart-define=BUGFENDER_NETWORK_ORIGIN=https://your-test-host` without a trailing slash. This is separate from the Bugfender ingestion URL.

# Documentation
For information on how to use our SDK, you can check the [documentation](https://docs.bugfender.com/docs/platforms/hybrid-platforms/bugfender-for-flutter) to configure your project.
