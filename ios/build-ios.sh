#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IOS_DIR="$ROOT/ios"
JNI_DIR="$ROOT/app/src/main/jni"
BUILD_ROOT="$IOS_DIR/build/cmake"
ARCHIVE_OUTPUT="$IOS_DIR/build/ipa"
XCFRAMEWORK_OUTPUT="$IOS_DIR/CayboardInputCore/Artifacts/CayboardNativeEngine.xcframework"
BUILD_DESTINATION="${IOS_BUILD_DESTINATION:-unsigned}"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "iOS packaging requires macOS and Xcode." >&2
  exit 2
fi

for tool in xcodebuild xcrun cmake ninja xcodegen; do
  command -v "$tool" >/dev/null || { echo "Missing required tool: $tool" >&2; exit 2; }
done

bash "$ROOT/scripts/prepare-ios-native-deps.sh"

if [[ ! -f "$ROOT/app/build/generated/ios-nine-key-resources/CayboardNineKeyResources.zip" ]]; then
  bash "$ROOT/gradlew" -p "$ROOT" :app:prepareIosNineKeyResources --no-daemon
fi

build_native() {
  local sdk="$1" arch="$2" build_dir="$3"
  local target="arm64-apple-ios"
  local sysroot
  sysroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
  if [[ "$sdk" == "iphonesimulator" ]]; then target="arm64-apple-ios-simulator"; fi
  cmake -S "$JNI_DIR" -B "$build_dir" -G Ninja \
    -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_OSX_SYSROOT="$sysroot" \
    -DCMAKE_OSX_ARCHITECTURES="$arch" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
    -DCMAKE_C_COMPILER="$(xcrun --sdk "$sdk" --find clang)" \
    -DCMAKE_CXX_COMPILER="$(xcrun --sdk "$sdk" --find clang++)" \
    -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER \
    -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY \
    -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DCMAKE_THREAD_LIBS_INIT=-pthread \
    -DENABLE_LOGGING=ON \
    -DUSE_SYSTEM_GTEST=OFF \
    -DUSE_SYSTEM_LIBZIP=OFF \
    -DWITH_LIBZIP=OFF \
    -DBUILD_DOCUMENTATION=OFF \
    -DBUILD_TEST=OFF \
    -DBUILD_TESTING=OFF \
    -DBUILD_TOOLS=OFF \
    -DBUILD_SHARED_LIBS=OFF \
    -DBUILD_SEPARATE_LIBS=OFF \
    -DBUILD_MERGED_PLUGINS=ON \
    -DBUILD_STATIC=ON \
    -DENABLE_THREADING=ON \
    -DENABLE_TIMESTAMP=OFF \
    -DOPENCC_SOURCE_PACKAGE_PROFILE=opencc \
    -DUSE_SYSTEM_MARISA=ON \
    -DUSE_SYSTEM_RAPIDJSON=OFF \
    -DUSE_SYSTEM_TCLAP=OFF \
    -DUSE_SYSTEM_GTEST=OFF \
    -DLEVELDB_BUILD_TESTS=OFF \
    -DLEVELDB_BUILD_BENCHMARKS=OFF \
    -DLEVELDB_INSTALL=OFF \
    -DSNAPPY_BUILD_TESTS=OFF \
    -DSNAPPY_BUILD_BENCHMARKS=OFF \
    -DSNAPPY_INSTALL=OFF \
    -DWITH_SNAPPY=ON \
    -DWITH_GFLAGS=OFF \
    -DWITH_GTEST=OFF \
    -DWITH_UNWIND=none \
    -DWITH_SYMBOLIZE=OFF \
    -DWITH_PKGCONFIG=OFF \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
    -DBUILD_DATA=OFF \
    -DOPENCC_ENABLE_INSTALL=OFF
  cmake --build "$build_dir" --target cayboard_ime_core --parallel 3
  mkdir -p "$build_dir/xcframework-slice"
  rm -f "$build_dir/xcframework-slice/libCayboardNativeEngine.a"
  archives=()
  while IFS= read -r archive; do
    [[ -n "$archive" ]] && archives+=("$archive")
  done < "$build_dir/cayboard-archive-inputs.txt"
  [[ "${#archives[@]}" -eq 8 ]] || { echo "Unexpected static archive manifest" >&2; exit 2; }
  for archive in "${archives[@]}"; do
    test -s "$archive" || { echo "Missing static dependency: $archive" >&2; exit 2; }
  done
  libtool -static -o "$build_dir/xcframework-slice/libCayboardNativeEngine.a" "${archives[@]}"
  test -s "$build_dir/xcframework-slice/libCayboardNativeEngine.a"
}

build_native iphoneos arm64 "$BUILD_ROOT/iphoneos-arm64"
build_native iphonesimulator arm64 "$BUILD_ROOT/iphonesimulator-arm64"

mkdir -p "$(dirname "$XCFRAMEWORK_OUTPUT")"
if [[ -e "$XCFRAMEWORK_OUTPUT" ]]; then
  rm -rf "$XCFRAMEWORK_OUTPUT"
fi
xcodebuild -create-xcframework \
  -library "$BUILD_ROOT/iphoneos-arm64/xcframework-slice/libCayboardNativeEngine.a" \
  -headers "$IOS_DIR/CayboardInputCore/Sources/CayboardNativeABI/include" \
  -library "$BUILD_ROOT/iphonesimulator-arm64/xcframework-slice/libCayboardNativeEngine.a" \
  -headers "$IOS_DIR/CayboardInputCore/Sources/CayboardNativeABI/include" \
  -output "$XCFRAMEWORK_OUTPUT"

(cd "$ROOT" && bash ./gradlew :app:prepareIosNineKeyResources --no-daemon)
mkdir -p "$IOS_DIR/build/bundle-resources"
cp "$ROOT/app/build/generated/ios-nine-key-resources/CayboardNineKeyResources.zip" \
  "$IOS_DIR/build/bundle-resources/CayboardNineKeyResources.zip"
cp "$ROOT/app/build/generated/ios-nine-key-resources/bundle.revision" \
  "$IOS_DIR/build/bundle-resources/bundle.revision"
(cd "$IOS_DIR" && xcodegen generate --spec project.yml)
(cd "$IOS_DIR/CayboardInputCore" && swift test)

mkdir -p "$ARCHIVE_OUTPUT"
SIGNING_ARGS=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' DEVELOPMENT_TEAM='')
if [[ "$BUILD_DESTINATION" == "signed" ]]; then
  if [[ -z "${IOS_DEVELOPMENT_TEAM:-}" ]]; then
    echo "IOS_DEVELOPMENT_TEAM is required for a signed device IPA." >&2
    exit 2
  fi
  SIGNING_ARGS=(CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM="$IOS_DEVELOPMENT_TEAM" -allowProvisioningUpdates)
fi

ARCHIVE_LOG="$ARCHIVE_OUTPUT/xcodebuild-archive.log"
if ! xcodebuild archive \
  -project "$IOS_DIR/Cayboard.xcodeproj" \
  -scheme Cayboard \
  -sdk iphoneos \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE_OUTPUT/Cayboard.xcarchive" \
  DEBUG_INFORMATION_FORMAT=dwarf-with-dsym \
  "${SIGNING_ARGS[@]}" > >(tee "$ARCHIVE_LOG") 2>&1; then
  echo "Xcode archive failed. Compiler and build diagnostics follow: $ARCHIVE_LOG" >&2
  grep -n -E -C 3 '(^|[[:space:]])error:|warning:|BUILD FAILED|ARCHIVE FAILED|SwiftCompile|CompileSwift' "$ARCHIVE_LOG" | tail -n 240 >&2 || true
  exit 1
fi

APP="$ARCHIVE_OUTPUT/Cayboard.xcarchive/Products/Applications/Cayboard.app"
test -d "$APP"
test -d "$APP/PlugIns/CayboardKeyboard.appex"
mkdir -p "$ARCHIVE_OUTPUT/Payload"
if [[ -e "$ARCHIVE_OUTPUT/Payload/Cayboard.app" ]]; then
  rm -rf "$ARCHIVE_OUTPUT/Payload/Cayboard.app"
fi
cp -R "$APP" "$ARCHIVE_OUTPUT/Payload/Cayboard.app"
rm -f "$ARCHIVE_OUTPUT/Cayboard-unsigned.ipa"
(cd "$ARCHIVE_OUTPUT" && /usr/bin/zip -0qry Cayboard-unsigned.ipa Payload)
if [[ "$BUILD_DESTINATION" == "signed" ]]; then
  if [[ -z "${IOS_EXPORT_OPTIONS_PLIST_BASE64:-}" ]]; then
    echo "IOS_EXPORT_OPTIONS_PLIST_BASE64 is required for a signed IPA export." >&2
    exit 2
  fi
  printf '%s' "$IOS_EXPORT_OPTIONS_PLIST_BASE64" | base64 --decode > "$ARCHIVE_OUTPUT/ExportOptions.plist"
  xcodebuild -exportArchive \
    -archivePath "$ARCHIVE_OUTPUT/Cayboard.xcarchive" \
    -exportPath "$ARCHIVE_OUTPUT/signed" \
    -exportOptionsPlist "$ARCHIVE_OUTPUT/ExportOptions.plist" \
    -allowProvisioningUpdates
  echo "Signed installable device IPA: $ARCHIVE_OUTPUT/signed/Cayboard.ipa"
else
  echo "Unsigned device IPA: $ARCHIVE_OUTPUT/Cayboard-unsigned.ipa"
fi
