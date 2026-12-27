#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
test -f fixtures/demo.zip || scripts/build-demo.sh
PYTHONPATH=tools/content python3 tests/test_content.py
