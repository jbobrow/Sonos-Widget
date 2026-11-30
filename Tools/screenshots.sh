#!/bin/sh
# Takes the App Store screenshots on the 6.9" iPhone simulator, using the app's staged
# screenshot mode (made-up speakers, no network). See AppStore/README.md.
#
#   ./Tools/screenshots.sh                  uses "iPhone 18 Pro Max"
#   ./Tools/screenshots.sh "iPhone 17 Pro Max"

set -e
cd "$(dirname "$0")/.."

DEVICE="${1:-iPhone 18 Pro Max}"
BUNDLE="com.jonbobrow.SonosWidget"
OUT="AppStore/screenshots/iPhone 6.9 plain"
DERIVED="build/screenshots"
APP="$DERIVED/Build/Products/Debug-iphonesimulator/SonosWidget.app"

echo "Starting $DEVICE..."
xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcrun simctl bootstatus "$DEVICE" -b >/dev/null

echo "Building..."
mkdir -p build
xcodebuild -project SonosWidget.xcodeproj -scheme SonosWidget -configuration Debug \
  -destination "platform=iOS Simulator,name=$DEVICE" -derivedDataPath "$DERIVED" \
  build > build/screenshots-build.log 2>&1 || {
    grep -E "error:|BUILD FAILED" build/screenshots-build.log | sort -u
    echo "Build failed. Full log: build/screenshots-build.log"
    exit 1
  }

xcrun simctl install "$DEVICE" "$APP"
xcrun simctl status_bar "$DEVICE" override --time "9:41" \
  --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100

mkdir -p "$OUT"

# shoot <file name> <launch arguments...>
shoot() {
  name="$1"
  shift
  xcrun simctl terminate "$DEVICE" "$BUNDLE" >/dev/null 2>&1 || true
  xcrun simctl launch "$DEVICE" "$BUNDLE" "$@" >/dev/null
  sleep 4
  xcrun simctl io "$DEVICE" screenshot --type=png "$OUT/$name.png" >/dev/null 2>&1
  echo "  $name.png"
}

echo "Light mode..."
xcrun simctl ui "$DEVICE" appearance light
shoot 1-remote          -screenshotDemo remote
shoot 2-one-speaker     -screenshotDemo remote -introPage 2
shoot 3-more-speakers   -screenshotDemo remote -introPage 3
shoot 4-add-widget      -screenshotDemo remote -introPage 1
shoot 5-away            -screenshotDemo remote -introPage 4
shoot 6-about           -screenshotDemo about

echo "Dark mode..."
xcrun simctl ui "$DEVICE" appearance dark
shoot 7-remote-dark         -screenshotDemo remote
shoot 8-more-speakers-dark  -screenshotDemo remote -introPage 3

xcrun simctl ui "$DEVICE" appearance light
xcrun simctl status_bar "$DEVICE" clear
xcrun simctl terminate "$DEVICE" "$BUNDLE" >/dev/null 2>&1 || true

echo "Saved to $OUT"
