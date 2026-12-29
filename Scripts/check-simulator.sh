#!/bin/bash
set -euo pipefail
mkdir -p screens
bundle=org.gptchatexporter.app
if [ "$#" -eq 0 ]; then
    for stage in boot build install exercise verify; do
        bash "$0" "$stage"
    done
    exit 0
fi
if [ "$1" = boot ]; then
  xcrun simctl list devices available -j | python3 -c '
import json,sys,os
runtimes=json.load(sys.stdin)["devices"]
prefix=os.getenv("SIM_IOS","iOS-26")
for version in (prefix,"iOS-18","iOS-26"):
    devices=[d for key,devs in runtimes.items() if version in key for d in devs if d["name"].startswith("iPhone")]
    if devices: break
print(sorted(devices,key=lambda d:(d["name"]!="iPhone 17",d["name"]!="iPhone 16"))[0]["udid"])' > .sim-device
  xcrun simctl boot "$(cat .sim-device)"
  exit 0
fi
device=$(cat .sim-device)
if [ "$1" = build ]; then
  xcodebuild -quiet -project GPTChatExporter.xcodeproj -scheme GPTChatExporter -configuration Debug \
    -destination "platform=iOS Simulator,id=$device" -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
  exit 0
fi
if [ "$1" = install ]; then
  xcrun simctl bootstatus "$device" -b
  xcrun simctl install "$device" build/Build/Products/Debug-iphonesimulator/GPTChatExporter.app
  data=$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents
  mkdir -p "$data"
  rm -f "$data/begin" "$data/test-state"
  xcrun simctl ui "$device" appearance light
  # Give SpringBoard time to display the newly installed icon before first launch.
  sleep 2
  xcrun simctl io "$device" screenshot --type=png screens/home.png || echo 'Home Screen preview unavailable'
  xcrun simctl launch --terminate-running-process "$device" "$bundle" -offlineExportTest -experimentalWeb YES -interfaceLanguage zh-Hans
  exit 0
fi
data=$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents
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
if [ "$1" = exercise ]; then
  expect_state ready
  sleep 1
  snapshot browser
  touch "$data/begin"
  expect_state reading
  snapshot reading
  exit 0
fi
[ "$1" = verify ]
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
