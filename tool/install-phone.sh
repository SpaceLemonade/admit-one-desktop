#!/bin/bash
# Install the phone version on an Android phone plugged in over USB (USB debugging on).
#   tool/install-phone.sh            install the release build already in build/
#   tool/install-phone.sh --build    build it first (flutter build apk --release --split-per-abi)
#   ANDROID_SERIAL=<serial> ...      choose the phone when more than one device is connected
# Keeps the app's data (the sign-in survives). Refuses while the app is playing something.
# The build is signed with the debug key, so a test build installed with `flutter run` can be
# replaced by it and the other way round.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Android/Sdk}
ADB=$ANDROID_HOME/platform-tools/adb
PKG=com.spacelemonade.admitone
# One APK per processor type, each carrying only its own copy of mpv and Flutter (a single APK
# for every phone would carry all three, ~70 MB). Modern phones are 64-bit ARM.
APK=build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
if [ "${1:-}" = "--build" ]; then
  mise exec -- flutter build apk --release --split-per-abi
fi
[ -f "$APK" ] || { echo "No release build in build/: run with --build."; exit 1; }
# the first USB device unless one was named (a phone may also be listed over Wi-Fi)
SERIAL=${ANDROID_SERIAL:-$("$ADB" devices -l | awk '$2 == "device" && / usb:/ {print $1; exit}')}
[ -n "$SERIAL" ] || { echo "No phone found over USB (is USB debugging on and the cable in?)."; exit 1; }
a() { timeout 120 "$ADB" -s "$SERIAL" "$@"; }
UID_=$(a shell pm list packages -U "$PKG" 2>/dev/null | sed -n "s/^package:$PKG uid://p" | tr -d '\r')
if [ -n "$UID_" ] && a shell dumpsys audio 2>/dev/null | grep -q "u/pid:$UID_/[0-9]* state:started"; then
  echo "Admit One is playing something on the phone; not installing over it."; exit 1
fi
echo "installing on $SERIAL"
a install -r "$APK" | tail -1
