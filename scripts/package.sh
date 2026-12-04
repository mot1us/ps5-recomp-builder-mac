#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
build="$root/.build"
release="$root/dist"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
mkdir -p "$build/module-cache" "$release"
stage=$(mktemp -d "$build/package.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
app="$stage/PS5 Recomp Builder.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
xcrun --sdk macosx swift -module-cache-path "$build/module-cache" scripts/icon.swift "$app/Contents/Resources/AppIcon.icns"
for arch in arm64 x86_64; do
  xcrun --sdk macosx swiftc -swift-version 5 -O -parse-as-library -module-cache-path "$build/module-cache" \
    -target "$arch-apple-macos13.0" Sources/*.swift -o "$build/RecompBuilder-$arch"
done
lipo -create "$build/RecompBuilder-arm64" "$build/RecompBuilder-x86_64" -output "$app/Contents/MacOS/RecompBuilder"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
mkdir -p "$app/Contents/Resources/Runtime"
install -m 644 Resources/Runtime/Dockerfile Resources/Runtime/worker.py "$app/Contents/Resources/Runtime/"
ditto Resources/Fonts "$app/Contents/Resources/Fonts"
cp Resources/projects.json "$app/Contents/Resources/projects.json"
install -m 644 LICENSE "$app/Contents/Resources/LICENSE.txt"
codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime "$app"
codesign --verify --strict --deep "$app"
archive="PS5-Recomp-Builder-$version-macOS.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/$archive"
if [[ -e "$build/PS5 Recomp Builder.app" ]]; then
  mv "$build/PS5 Recomp Builder.app" "$stage/previous.app"
fi
mv "$app" "$build/PS5 Recomp Builder.app"
mv "$stage/$archive" "$release/$archive"
(cd "$release" && shasum -a 256 "$archive" > "$archive.sha256")
cat "$release/$archive.sha256"
