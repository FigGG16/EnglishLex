#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p .work
result=0
stage(){
 echo "=== $1 ==="
 local code=0
 "$@" || code=$?
 case $code in
 0) echo "PASS $1";;
 2) echo "BLOCKED $1"; if [[ $result == 0 ]]; then result=2; fi;;
 *) echo "FAIL $1";result=1;;
 esac
}
stage scripts/doctor.sh
stage scripts/build-demo.sh
stage scripts/test-content.sh
stage python3 scripts/test-observations.py
stage swift test
stage scripts/test-ios.sh
exit "$result"
