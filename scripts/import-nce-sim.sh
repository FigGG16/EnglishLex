#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
: "${SIM_ID:?Set SIM_ID to the target booted EnglishLex simulator}"
bundle=local.study.EnglishLex
app=.work/DerivedData/Build/Products/Debug-iphonesimulator/EnglishLex.app
test -d "$app"
xcrun simctl terminate "$SIM_ID" "$bundle" 2>/dev/null || true
xcrun simctl install "$SIM_ID" "$app"
dir="$(xcrun simctl get_app_container "$SIM_ID" "$bundle" data)/Library/Application Support/NCE-Inbox"
mkdir -p "$dir"
test ! -e "$dir/result.txt" || mv "$dir/result.txt" "$dir/result-$(date +%s).txt"
if [[ ${1:-} == --pilot ]];then
  cp private/nce/nce.b02.pilot.r1.zip "$dir/nce.b02.zip"
else
  for n in 01 02 03 04; do cp "private/nce/nce.b$n.r2.zip" "$dir/nce.b$n.zip"; done
fi
xcrun simctl launch "$SIM_ID" "$bundle" --import-nce
for i in {1..300};do
 if [[ -s "$dir/result.txt" ]];then
  cat "$dir/result.txt";echo
  if grep -q FAIL "$dir/result.txt";then exit 1;fi
  for n in 01 02 03 04; do
    if [[ -f "$dir/nce.b$n.zip" ]];then rm "$dir/nce.b$n.zip"; fi
  done
  exit 0
 fi
 sleep 1
done
exit 1
