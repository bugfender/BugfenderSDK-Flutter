import 'dart:async';
import 'package:flutter/widgets.dart';

import 'package:flutter_bugfender/flutter_bugfender_interface.dart';

final _flutterBugfenderInterface = FlutterBugfenderInterface.instance;

/// The version of the flutter_bugfender SDK
const int flutterBugfenderVersion = 20261202;

enum LogLevel { trace, debug, info, warning, error, fatal }

/// Obfuscated request fields returned by a request obfuscation handler.
class NetworkRequestData {
  final String url;
  final Map<String, String> headers;
  final String? body;

  const NetworkRequestData({
    required this.url,
    required this.headers,
    this.body,
  });
}

/// Obfuscated response fields returned by a response obfuscation handler.
class NetworkResponseData {
  final Map<String, String> headers;
  final String? body;

  const NetworkResponseData({
    required this.headers,
    this.body,
  });
}

/// Request obfuscation: receive URL, headers and body; return possibly redacted values.
typedef NetworkLoggingRequestObfuscationHandler = NetworkRequestData Function(
  String url,
  Map<String, String> headers,
  String? body,
);

/// Response obfuscation: receive headers and body; return possibly redacted values.
typedef NetworkLoggingResponseObfuscationHandler = NetworkResponseData Function(
  Map<String, String> headers,
  String? body,
);

class FlutterBugfender {
  /// Init Bugfender with the following parameteres:
  ///  - [appKey] - The app key to log into
  ///  - [apiUri] - Base URL to Bugfender API
  ///  - [baseUri] - Base URL to Bugfender web dashboard
  ///  - [maximumLocalStorageSize] - Set the maximum size to store local log
  ///  files, in bytes. Defaults to 5 MB (Mobile specific).
  ///  - [printToConsole] - Print to console when Bugfender logging methods are
  ///  called. Defaults to `true`.
  ///  - [enableUIEventLogging] - Register a handler for most common UI
  ///  events to report them to Bugfender. Defaults to `true`.
  ///  - [enableCrashReporting] Register error handler for native uncaught
  ///  errors that reports a crash to Bugfender. Defaults to `true`.
  ///  - [enableAndroidLogcatLogging] - Logs all logs written via Logcat.
  ///  Defaults to `false`.
  ///  - [overrideDeviceName] - Sets the name for the device. If the Device
  ///  Name is not set, then the device model will be automatically sent.
  ///  Deprecated, prefer `FlutterBugfender.setDeviceString()` instead.
  ///  - [version] - App version identifier (Web specific)
  ///  - [build] - App build identifier (Web specific)
  static Future<void> init(
    String appKey, {
    Uri? apiUri,
    Uri? baseUri,
    int? maximumLocalStorageSize,
    bool printToConsole = true,
    bool enableUIEventLogging = true,
    bool enableCrashReporting = true,
    bool enableAndroidLogcatLogging = false,
    @Deprecated('Prefer `setDeviceString()` instead')
    String? overrideDeviceName,
    String? version,
    String? build,
  }) async {
    WidgetsFlutterBinding.ensureInitialized();
    await _flutterBugfenderInterface.init(
      appKey,
      apiUri: apiUri,
      baseUri: baseUri,
      maximumLocalStorageSize: maximumLocalStorageSize,
      enableAndroidLogcatLogging: enableAndroidLogcatLogging,
      enableCrashReporting: enableCrashReporting,
      enableUIEventLogging: enableUIEventLogging,
      overrideDeviceName: overrideDeviceName,
      printToConsole: printToConsole,
      version: version,
      build: build,
    );
    // Automatically set SDK type to "flutter" with the SDK version
    await setSDKType('flutter', flutterBugfenderVersion);
  }

  /// Helper method to allow Bugfender to detect uncaught exceptions and
  /// report them.
  ///
  /// This method should be used inside main() method and must wrap the call to
  /// runApp():
  ///
  /// ```dart
  /// void main() {
  ///   FlutterBugfender.handleUncaughtErrors(() async {
  ///     runApp(new MyApp());
  ///   });
  /// }
  /// ```
  static void handleUncaughtErrors<R>(R body()) async {
    FlutterError.onError = (FlutterErrorDetails details) async {
      FlutterError.presentError(details);

      await FlutterBugfender.sendCrash(
          details.exception.toString(), details.stack?.toString() ?? "");
    };
    runZonedGuarded(() {
      body();
    }, (Object error, StackTrace stack) async {
      await FlutterBugfender.sendCrash(error.toString(), stack.toString());
    });
  }

  /// Set a custom device key-value
  static Future<void> setDeviceString(String key, String value) =>
      _flutterBugfenderInterface.setDeviceString(key, value);

  /// Set a custom device key-value
  static Future<void> setDeviceInt(String key, int value) =>
      _flutterBugfenderInterface.setDeviceInt(key, value);

  /// Set a custom device key-value
  static Future<void> setDeviceFloat(String key, double value) =>
      _flutterBugfenderInterface.setDeviceFloat(key, value);

  /// Set a custom device key-value
  static Future<void> setDeviceBool(String key, bool value) =>
      _flutterBugfenderInterface.setDeviceBool(key, value);

  /// Remove a device key
  @Deprecated('use removeDeviceKey')
  static Future<void> removeDeviceString(String key) =>
      _flutterBugfenderInterface.removeDeviceKey(key);

  /// Remove a device key
  static Future<void> removeDeviceKey(String key) =>
      _flutterBugfenderInterface.removeDeviceKey(key);

  /// Send a crash to Bugfender
  static Future<Uri> sendCrash(String title, String stacktrace) =>
      _flutterBugfenderInterface.sendCrash(title, stacktrace);

  /// Send an issue to Bugfender
  static Future<Uri> sendIssue(String title, String text) =>
      _flutterBugfenderInterface.sendIssue(title, text);

  /// Send an issue to Bugfender
  @Deprecated("Use sendIssue instead")
  static Future<Uri> sendIssueMarkdown(String title, String markdown) =>
      _flutterBugfenderInterface.sendIssueMarkdown(title, markdown);

  /// Send an issue to Bugfender
  static Future<Uri> sendUserFeedback(String title, String text) =>
      _flutterBugfenderInterface.sendUserFeedback(title, text);

  /// Force enable sending logs and crashes to Bugfender and remember until reverted
  static Future<void> setForceEnabled(bool enabled) =>
      _flutterBugfenderInterface.setForceEnabled(enabled);

  /// Set the SDK type identifier with name and version (e.g., "flutter", 40000)
  static Future<void> setSDKType(String sdkName, int sdkVersion) =>
      _flutterBugfenderInterface.setSDKType(sdkName, sdkVersion);

  /// Force enable sending logs and crashes to Bugfender, only for this session
  static Future<void> forceSendOnce() =>
      _flutterBugfenderInterface.forceSendOnce();

  /// Gets the URL to see the logs of this device
  static Future<Uri> getDeviceUri() =>
      _flutterBugfenderInterface.getDeviceUri();

  /// Gets the URL to see the logs of this session
  static Future<Uri> getSessionUri() =>
      _flutterBugfenderInterface.getSessionUri();

  /// Send a log. Use this method if you need more control over the data sent
  /// while logging
  static Future<void> sendLog(
          {int line = 0,
          String method = "",
          String file = "",
          LogLevel level = LogLevel.debug,
          String tag = "",
          String text = ""}) =>
      _flutterBugfenderInterface.sendLog(
          line: line,
          method: method,
          file: file,
          level: level,
          tag: tag,
          text: text);

  /// Log something.
  static Future<void> log(String value) =>
      _flutterBugfenderInterface.log(value);

  /// Send a log with fatal level.
  static Future<void> fatal(String value) =>
      _flutterBugfenderInterface.fatal(value);

  /// Send a log with error level.
  static Future<void> error(String value) =>
      _flutterBugfenderInterface.error(value);

  /// Send a log with warning level.
  static Future<void> warn(String value) =>
      _flutterBugfenderInterface.warn(value);

  /// Send a log with info level.
  static Future<void> info(String value) =>
      _flutterBugfenderInterface.info(value);

  /// Send a log with trace level.
  static Future<void> trace(String value) =>
      _flutterBugfenderInterface.trace(value);

  /// Send a log with debug level.
  static Future<void> debug(String value) =>
      _flutterBugfenderInterface.debug(value);

  /// Show a screen which asks for feedback.
  /// Once the user closes the modal or sends the feedback the Future promise resolves with the result.
  static Future<Uri?> getUserFeedback(
          {String title = "Feedback",
          String hint = "Please insert your feedback here and click send",
          String subjectHint = "Subject…",
          String messageHint = "Your feedback…",
          String sendButtonText = "Send",
          String cancelButtonText = "Close"}) =>
      _flutterBugfenderInterface.getUserFeedback(
          title: title,
          hint: hint,
          subjectHint: subjectHint,
          messageHint: messageHint,
          sendButtonText: sendButtonText,
          cancelButtonText: cancelButtonText);

  /// Enable or disable network request/response capture. Defaults to `false`.
  ///
  /// Captured entries are sent as logs tagged `bf_network`.
  /// On Android, apps using OkHttp/Ktor also need the corresponding Bugfender
  /// interceptor/plugin. On web, `fetch` and `XMLHttpRequest` are intercepted.
  /// On iOS, eligible URLSession traffic is captured. For Dart HTTP on
  /// mobile, wrap a package:http client in BugfenderHttpClient or add
  /// BugfenderDioInterceptor to Dio. The native hooks cannot see dart:io.
  static Future<void> setNetworkLoggingEnabled(bool enabled) =>
      _flutterBugfenderInterface.setNetworkLoggingEnabled(enabled);

  /// Capture request and response bodies (full mode). Defaults to `false`.
  static Future<void> setNetworkLoggingCaptureBodies(bool capture) =>
      _flutterBugfenderInterface.setNetworkLoggingCaptureBodies(capture);

  /// Capture response bodies only for HTTP status codes >= 400 when full body
  /// capture is disabled. Defaults to `false`.
  static Future<void> setNetworkLoggingCaptureErrorResponseBodies(
          bool capture) =>
      _flutterBugfenderInterface
          .setNetworkLoggingCaptureErrorResponseBodies(capture);

  /// Filter which URLs are captured. Patterns support plain substrings and
  /// wildcards (for example `https://*.example.com/*`). Pass `null` for either
  /// list to leave that filter unset.
  static Future<void> setNetworkLoggingURLFilter(
          {List<String>? allowlist, List<String>? denylist}) =>
      _flutterBugfenderInterface.setNetworkLoggingURLFilter(
          allowlist: allowlist, denylist: denylist);

  /// Limit how many network logs are captured per calendar minute.
  /// Pass `null` to disable the limit. Dart clients in the same isolate share
  /// a counter separate from the native SDK.
  static Future<void> setNetworkLoggingMaxRequestsPerMinute(int? count) =>
      _flutterBugfenderInterface.setNetworkLoggingMaxRequestsPerMinute(count);

  /// Optional request obfuscation handler applied before a network log is sent.
  /// Pass `null` to clear the handler.
  static Future<void> setNetworkLoggingRequestObfuscationHandler(
          NetworkLoggingRequestObfuscationHandler? handler) =>
      _flutterBugfenderInterface
          .setNetworkLoggingRequestObfuscationHandler(handler);

  /// Optional response obfuscation handler applied before a network log is sent.
  /// Pass `null` to clear the handler.
  static Future<void> setNetworkLoggingResponseObfuscationHandler(
          NetworkLoggingResponseObfuscationHandler? handler) =>
      _flutterBugfenderInterface
          .setNetworkLoggingResponseObfuscationHandler(handler);
}
