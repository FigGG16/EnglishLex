#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
command -v xcodebuild >/dev/null || { echo 'BLOCKED Xcode'; exit 2; }
test -d .build/checkouts/swift-fsrs && test -d .build/checkouts/ZIPFoundation || swift package resolve
test -f fixtures/demo.zip || scripts/build-demo.sh
id=${SIM_ID:-$(xcrun simctl list devices available -j | python3 -c 'import json,sys;print(next((d["udid"] for a in reversed(list(json.load(sys.stdin)["devices"].values())) for d in a if "iPhone" in d["name"]),""))')}
test -n "$id" || { echo 'BLOCKED iPhone simulator'; exit 2; }
echo "iOS Simulator $id"
xcodebuild -skipPackageUpdates -scmProvider system -project EnglishLex.xcodeproj -scheme EnglishLex -destination "platform=iOS Simulator,id=$id" -derivedDataPath .work/DerivedData -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
