# flutter_bugfender_example

Demonstrates how to use the flutter_bugfender plugin with Bugfender SDK on iOS, Android, and Web.

## Getting Started

### Prerequisites

1. Flutter SDK installed (see [Flutter documentation](https://flutter.io/))
2. A Bugfender app key (get one at [bugfender.com](https://bugfender.com))

### Setup

1. **Get dependencies:**
   ```bash
   flutter pub get
   ```

2. **Configure your Bugfender app key:**
   
   Open `lib/main.dart` and replace `"<INSERT YOUR BUGFENDER APP KEY>"` with your actual Bugfender app key:
   ```dart
   await FlutterBugfender.init("<INSERT YOUR BUGFENDER APP KEY>",
       printToConsole: true,
       enableCrashReporting: true,
       ...
   ```

### Running the Example App

#### Web

**Option 1: Run in Chrome (recommended for development)**
```bash
flutter run -d chrome
```

**Option 2: Run with web server**
```bash
flutter run -d web-server
```
This will start a local web server (usually on `http://localhost:8080`).

**Note:** If web support is not enabled, run:
```bash
flutter config --enable-web
```

#### iOS

```bash
flutter run -d ios
```

**Note:** Requires Xcode and iOS Simulator or a physical iOS device.

#### Android

```bash
flutter run -d android
```

**Note:** Requires Android Studio, Android SDK, and an emulator or physical Android device.

### Local network check

The [network check](lib/network_check.dart) runs on an Android emulator or iOS simulator with a local Bugfender stack on port 3100. It starts a temporary HTTP server on the device and sends only synthetic requests. Put the local test app key in a private JSON file outside the repository as `{"BUGFENDER_APP_KEY":"<local app key>"}`. Run the following commands from `example/` with your own paths and `DEVICE_ID` set to the emulator or simulator ID.

For Android, use a local Maven repository containing the patched core AAR and POM. Set the version to the exact local build you have. The override applies only to the example and only to `com.bugfender.sdk:android`. It keeps the published OkHttp adapter. Omit the repository variable if you installed the patched version in Maven Local.

```sh
ORG_GRADLE_PROJECT_bugfenderAndroidLocalRepository=/path/to/local-maven \
ORG_GRADLE_PROJECT_bugfenderAndroidLocalVersion=4.1.1-local.3 \
flutter run -d "$DEVICE_ID" -t lib/network_check.dart \
  --dart-define-from-file=/path/to/local-app.json
```

For iOS, use the same Flutter command without the Gradle variables. Normal builds with no override use the published SDK. **Android core 4.1.0 lacks default native header masking in metadata mode.** The override does not change the SDK used by other apps.

The app confirms that the local server received the original headers and the Dart caller received a stream error. In the Network tab, check the two entries under `/android` or `/ios`.

- `/native-headers` should show HTTP 200, masked `Authorization`, `Cookie` and `Set-Cookie`, and the original `X-Example` header in both directions.
- `/truncated` should show a single HTTP 200 with a transport error. The server deliberately closes the connection after 8 of 32 bytes.

Neither entry should contain a body.

### What the Example Demonstrates

The example app demonstrates various Bugfender features:

- **Logging:** Different log levels (fatal, error, warn, info, debug, trace)
- **Device Information:** Setting device keys (string, int, float, bool)
- **Issues & Crashes:** Sending crashes, issues, and user feedback
- **URLs:** Getting device and session URLs
- **User Feedback:** Showing the feedback screen
- **Error Handling:** Demonstrating exception and error reporting

### Troubleshooting

- **Web:** Ensure the `bugfender.js` asset is properly loaded. The plugin automatically loads it at runtime.
- **iOS:** Make sure CocoaPods dependencies are installed: `cd ios && pod install`
- **Android:** Ensure the Android SDK and build tools are properly configured.
