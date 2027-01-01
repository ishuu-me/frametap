#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
app="$tmp/staging/FrameTap.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources" "$tmp/Icon.iconset" Release
for arch in arm64 x86_64; do
 swiftc -swift-version 6 -warnings-as-errors -parse-as-library -O -whole-module-optimization -target "$arch-apple-macos15.0" Sources/*.swift -o "$tmp/$arch"
done
lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$app/MacOS/FrameTap"
cp Info.plist "$app/"
swift Icon.swift "$tmp/icon.png"
for n in 16 32 128 256 512;do
 sips -z $n $n "$tmp/icon.png" --out "$tmp/Icon.iconset/icon_${n}x${n}.png" >/dev/null
 sips -z $((2*n)) $((2*n)) "$tmp/icon.png" --out "$tmp/Icon.iconset/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$tmp/Icon.iconset" -o "$app/Resources/FrameTap.icns"
codesign --force --sign - --options runtime "$tmp/staging/FrameTap.app"
ditto "$tmp/staging/FrameTap.app" Release/FrameTap.app
codesign --verify --strict Release/FrameTap.app
ln -s /Applications "$tmp/staging/Applications"
hdiutil create -ov -volname "FrameTap" -srcfolder "$tmp/staging" -format UDZO Release/FrameTap.dmg
hdiutil verify Release/FrameTap.dmg
