#!/bin/bash
set -euo pipefail
mkdir -p screens
device=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
items=[d for key,devs in json.load(sys.stdin)["devices"].items() if "iOS" in key for d in devs if d["name"].startswith("iPhone")]
print(sorted(items,key=lambda d:(d["name"]!="iPhone 17",d["name"]!="iPhone 16"))[0]["udid"])')
bundle=org.gptchatexporter.app
xcrun simctl bootstatus "$device" -b
xcodebuild -quiet -project GPTChatExporter.xcodeproj -scheme GPTChatExporter -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
xcrun simctl install "$device" build/Build/Products/Debug-iphonesimulator/GPTChatExporter.app
data=$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents
mkdir -p "$data"
rm -f "$data/begin" "$data/test-state"
xcrun simctl ui "$device" appearance light
xcrun simctl launch --terminate-running-process "$device" "$bundle" -offlineExportTest -experimentalWeb YES -interfaceLanguage zh-Hans
snapshot() {
  xcrun simctl io "$device" screenshot --type=png "screens/$1.png"
}
expect_state() {
  for attempt in {1..240}; do
    state=$(cat "$data/test-state" 2>/dev/null || true)
    if [ "$state" = "$1" ]; then echo "Verified $state"; return 0; fi
    if [[ "$state" == failed-* ]]; then echo "$state"; snapshot failure; exit 1; fi
    sleep 0.2
  done
  echo "Expected $1, got $state"; snapshot timeout; exit 1
}
expect_state ready
sleep 1
snapshot browser
touch "$data/begin"
expect_state reading
snapshot reading
expect_state passed
sleep 1
snapshot result
xcrun simctl ui "$device" appearance dark
sleep 1
snapshot dark
xcrun simctl ui "$device" content_size accessibility-large
sleep 1
snapshot large
echo 'Verified all 660 messages in original order from WebKit to written JSON.'
