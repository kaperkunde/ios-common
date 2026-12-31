#!/bin/bash
# What CI checks on a Mac, whichever Mac it is: the tests on a simulator, and a build for a device.
set -euo pipefail
cd "$(dirname "$0")/.."

xcodebuild -version
udid=$(xcrun simctl list devices available -j | jq -r '
  [.devices | to_entries[] | select(.key | contains(".iOS-")) | .value[]
    | select(.name | startswith("iPhone"))] | last | .udid')
xcodebuild test -scheme IOSCommon -destination "platform=iOS Simulator,id=$udid"
xcodebuild build -quiet -scheme IOSCommon -destination 'generic/platform=iOS'
