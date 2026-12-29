#!/bin/sh
# Builds MacUsage.app in the repo root.
set -eu
cd "$(dirname "$0")"

swift build -c release
rm -rf MacUsage.app
mkdir -p MacUsage.app/Contents/MacOS
cp Info.plist MacUsage.app/Contents/
cp "$(swift build -c release --show-bin-path)/MacUsage" MacUsage.app/Contents/MacOS/
codesign --force --sign - MacUsage.app
