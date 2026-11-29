# Cayboard iOS

This directory contains the first iOS system-keyboard target: offline Chinese nine-key input backed by the same Rime/T9 engine and bundled dictionaries used by Cayboard on Android.

## Build on macOS

Requirements: Xcode 16 or newer, XcodeGen 2.42 or newer, CMake 3.22.1, Ninja, Python 3, and the Xcode command-line tools. The app and keyboard extension share `group.com.cayboard.shared`.

```sh
cd ios
bash ../gradlew -p ../app :app:prepareIosNineKeyResources --no-daemon
./build-ios.sh
```

The script compiles the native engine for iOS device and simulator, combines it into an XCFramework, generates the Xcode project, runs the Swift contract tests, and archives an unsigned device IPA. The IPA can be installed only after signing with an Apple Development or Distribution identity and matching App Group provisioning profiles.

The GitHub Actions workflow `iOS IPA` runs the same archive and uploads the device IPA and Xcode archive. A public CI run can build an unsigned IPA, which cannot be installed on an iPhone. A signed IPA also requires an Apple signing certificate and provisioning profiles for both bundle identifiers, in addition to `IOS_DEVELOPMENT_TEAM` and `IOS_EXPORT_OPTIONS_PLIST_BASE64`. The export plist must use the same distribution method as those profiles.

## Offline data

The host app validates and unpacks the bundled nine-key archive into the App Group, then runs Rime deployment before publishing the active dictionary revision. The keyboard extension only reads that deployed revision. It does not download dictionaries or build them while presenting the keyboard.

The build requires network access to resolve the pinned source dictionary archive and CC-BY T9 grammar when they are not in the Gradle cache. The shipped app contains those resources and has no networking permission or network requests.
