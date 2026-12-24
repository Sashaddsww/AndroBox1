#!/usr/bin/env bash
set -euo pipefail

# The initial repository contains Flutter sources but no Gradle Android scaffold.
# Generate only the platform scaffolding in a temporary folder, then merge it
# without replacing AndroBox's native MethodChannel Activity.
# Hand-written Java sources next to MainActivity are kept as-is.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

flutter create --platforms=android --org com.androbox --project-name app --overwrite "$TMP/project"
cp -a "$TMP/project/android/." "$ROOT/android/"

# Keep the hand-written Java FlutterActivity; Flutter's generated Kotlin version
# would declare the same MainActivity class and has no AndroBox native bridge.
rm -f "$ROOT/android/app/src/main/kotlin/com/androbox/app/MainActivity.kt"
mkdir -p "$ROOT/android/app/src/main/java/com/androbox/app"

# The generated template gets its identity from --project-name app, yielding
# the required applicationId com.androbox.app. Android app label stays branded.
if [[ -f "$ROOT/android/app/src/main/AndroidManifest.xml" ]]; then
  sed -i 's/android:label="app"/android:label="AndroBox"/' "$ROOT/android/app/src/main/AndroidManifest.xml"
  # The template's release manifest has no INTERNET permission (it replaced ours
  # above). The guest needs a loopback socket to answer U-Boot.
  if ! grep -q 'android.permission.INTERNET' "$ROOT/android/app/src/main/AndroidManifest.xml"; then
    sed -i '0,/<application/s//<uses-permission android:name="android.permission.INTERNET" \/>\n    <application/' "$ROOT/android/app/src/main/AndroidManifest.xml"
  fi
  grep -q 'android.permission.INTERNET' "$ROOT/android/app/src/main/AndroidManifest.xml"
fi
if [[ -f "$ROOT/android/app/build.gradle.kts" ]]; then
  sed -i 's/minSdk = flutter.minSdkVersion/minSdk = 26/' "$ROOT/android/app/build.gradle.kts"
  sed -i '/^android {/a\    packaging { jniLibs { useLegacyPackaging = true; keepDebugSymbols += "**/libqemu-system-aarch64.so" } }' "$ROOT/android/app/build.gradle.kts"
elif [[ -f "$ROOT/android/app/build.gradle" ]]; then
  sed -i 's/minSdkVersion flutter.minSdkVersion/minSdkVersion 26/' "$ROOT/android/app/build.gradle"
  sed -i '/^android {/a\    packagingOptions { jniLibs { useLegacyPackaging true; keepDebugSymbols += "**/libqemu-system-aarch64.so" } }' "$ROOT/android/app/build.gradle"
fi
