#!/bin/sh
set -eu
tools_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
project_dir=$(dirname -- "$tools_dir")
app_path=${1:-/tmp/KITT-Microphone.app}
mkdir -p "$app_path/Contents/MacOS"
cp "$tools_dir/MacSpeechBridge/Info.plist" "$app_path/Contents/Info.plist"
swiftc -module-cache-path /tmp/kitt-mac-speech-module-cache -parse-as-library \
  -target arm64-apple-macos14.0 -framework SwiftUI -framework Speech -framework AVFoundation \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$tools_dir/MacSpeechBridge/Info.plist" \
  "$project_dir/KITTVisionPro/Models/VoiceSession.swift" \
  "$project_dir/KITTVisionPro/Models/SpeechBridgeMessages.swift" \
  "$tools_dir/MacSpeechBridge/MacSpeechBridgeApp.swift" \
  -o "$app_path/Contents/MacOS/KITTMacSpeechBridge"
codesign --force --sign - --identifier org.projecthologram.KITTMacSpeechBridge "$app_path"
