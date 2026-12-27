#!/bin/bash
set -eu
blocked=0
for tool in python3 ffmpeg ffprobe say swift xcodebuild xcrun; do
 command -v "$tool" || { echo "BLOCKED $tool"; blocked=2; }
done
for tool in pdftotext pdftoppm tesseract; do command -v "$tool" || echo "BLOCKED optional $tool"; done
python3 -c 'import sys,jsonschema;print(sys.version);assert sys.version_info>=(3,11)' || { echo "BLOCKED Python 3.11+ or jsonschema";blocked=2; }
swift --version || blocked=2
xcodebuild -version || blocked=2
xcrun simctl list devices available | grep iPhone || blocked=2
exit "$blocked"
