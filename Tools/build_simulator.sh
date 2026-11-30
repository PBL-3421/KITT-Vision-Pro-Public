#!/bin/sh
# Xcode must embed simulated entitlements; post-build signing alone is insufficient.
set -eu
tools_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
project_dir=$(dirname -- "$tools_dir")
derived_path=${1:-/tmp/kitt-vision-build}
xcodebuild -project "$project_dir/KITTVisionPro.xcodeproj" -scheme KITTVisionPro \
  -sdk xrsimulator -destination 'generic/platform=visionOS Simulator' \
  -derivedDataPath "$derived_path" CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
  CODE_SIGN_ENTITLEMENTS="$tools_dir/Simulator.entitlements" build
