# Building the app

## What you need

- [Flutter](https://docs.flutter.dev/get-started/install), a recent stable version with Dart 3.12.2 or later
- Git
- For each system:

| To build for | On | You also need |
|---|---|---|
| Web | Any | |
| Linux | Linux | What Flutter lists for Linux, and `libsecret` with its headers |
| Windows | Windows | Visual Studio with "Desktop development with C++" |
| Android | Any | Android SDK with API 37, and Java 17 or later |
| macOS, iOS | Mac | Xcode |

`flutter doctor` tells what is missing.

## 1. Prepare

In the folder of the source:

```bash
flutter pub get
```

```bash
dart run cli/generate_build_inf.dart
```

The second one is needed **before the first build and after every change of branch**. It writes the version, the branch and the policies into files that aren't in the repository. Without it, the build fails.

> [!NOTE]
> It also writes the build number into `pubspec.yaml`. Leave that out of your commits.

## 2. Build

| For | Command | Result |
|---|---|---|
| Trying it out | `flutter run` | |
| Web | `flutter build web` | `build/web` |
| Linux | `flutter build linux` | `build/linux/x64/release/bundle` |
| Windows | `flutter build windows` | `build\windows\x64\runner\Release` |
| Android | `flutter build apk` | `build/app/outputs/flutter-apk/app-release.apk` |
| macOS | `flutter build macos` | `build/macos/Build/Products/Release/Switchboard.app` |
| iOS | `flutter build ipa` | `build/ios/ipa` |

## With your own servers

If you [run your own Atlantis and CDN](/backend), give their addresses to every build:

```bash
flutter build apk --dart-define=ATLANTIS_URL=https://accounts.example.com --dart-define=CDN_URL=https://cdn.example.com
```

The address of the Switchboard server is not fixed: people enter it when they first start the app, under the custom server.

> [!CAUTION]
> To hand out your build, use an app ID of your own instead of `com.zontreck.switchboard`, and put your own terms and privacy policy into `assets/tos.md` and `assets/privacypolicy.md`.

## Signing

### Android

Without a key, the app is signed with your debug key. That is enough for your own phone. For others, set these before building:

| Environment | |
|---|---|
| `KEYSTORE_FILE` | Where the keystore is |
| `KEYSTORE_PASSWORD` | Its password |
| `KEY_ALIAS` | The key in it |
| `KEY_PASSWORD` | The key's password |

`flutter build appbundle` makes the package for Google Play.

### macOS

```bash
tools/macos-sign.sh build/macos/Build/Products/Release/Switchboard.app macos/Runner/Release.entitlements
```

signs the app with a "Developer ID Application" certificate. Then `tools/macos-dmg.sh` makes a disk image, `tools/macos-installer.sh` an installer, and `tools/macos-app-store.sh` the package for the Mac App Store. Each script explains its settings at its top. With `MACOS_NOTARIZE=true`, Apple also notarizes the result.

Without a certificate, the app runs on your own Mac only.

### iOS

Open `ios/Runner.xcworkspace` in Xcode once, and choose your own team and app ID.

### Windows

```powershell
powershell -ExecutionPolicy Bypass -File tools\windows-installer.ps1
```

makes `build\windows-installer\switchboard-windows-setup.exe`. It downloads Inno Setup by itself. The installer isn't signed, so Windows warns about it.

## Everything at once

On Linux, this builds the tools, Linux, the web and Android into `outputs`:

```bash
./localbuild.sh
```

Name the parts to build only some, such as `./localbuild.sh linux web`.

> [!WARNING]
> It deletes `outputs` and earlier builds first.
