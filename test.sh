#!/bin/bash
# Runs Jot's tests: every feature end-to-end, then a performance check.
# Each run uses a fresh, empty data folder — your real notes are never touched.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
SRC=$(ls Sources/*.swift | grep -v '/main.swift$')
swiftc -O $SRC Tests/*.swift -o build/JotTests \
  -framework AppKit -framework Carbon -framework ServiceManagement \
  -framework CoreSpotlight -framework UserNotifications -framework PDFKit
status=0
for s in features perf; do
  HOME_DIR=$(mktemp -d)
  CFFIXED_USER_HOME="$HOME_DIR" build/JotTests "$s" || status=1
  rm -rf "$HOME_DIR"
done
exit $status
