#!/bin/sh
# Builds Caffeinate.app in the repo root.
set -eu
cd "$(dirname "$0")"

swift build -c release
rm -rf Caffeinate.app
mkdir -p Caffeinate.app/Contents/MacOS
cp Info.plist Caffeinate.app/Contents/
cp "$(swift build -c release --show-bin-path)/Caffeinate" Caffeinate.app/Contents/MacOS/
codesign --force --sign - Caffeinate.app
