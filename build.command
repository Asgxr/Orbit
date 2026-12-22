#!/bin/zsh
set -eu
cd "${0:A:h}"
dir=../Orbit.app/Contents
mkdir -p "$dir/MacOS"
cp Info.plist "$dir/"
swiftc -module-cache-path "$TMPDIR/OrbitModules" -O main.swift Documents.swift Layout.swift RussianOCR.swift -o "$dir/MacOS/Orbit"
codesign --force --sign - --entitlements sandbox.plist ../Orbit.app
