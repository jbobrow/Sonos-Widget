#!/bin/sh
# Compiles the app and widget for the iOS Simulator (no signing needed) and writes build.log.
# Usage: ./Tools/build.sh
cd "$(dirname "$0")/.." || exit 1
xcodebuild -project SonosWidget.xcodeproj -scheme SonosWidget \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build > build.log 2>&1
status=$?
grep -E "error:|BUILD (SUCCEEDED|FAILED)" build.log | sort -u
exit $status
