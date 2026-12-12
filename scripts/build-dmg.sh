#!/bin/bash
# Builds a universal, ad-hoc signed Dawck.app and packs it into a disk image.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="4.0"
command -v xcodegen >/dev/null && xcodegen generate
rm -rf build && mkdir -p build
xcodebuild -project Dawck.xcodeproj -scheme Dawck -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build/derived \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- build
APP="build/derived/Build/Products/Release/Dawck.app"
mkdir -p build/dmg
cp -R "$APP" build/dmg/
ln -s /Applications build/dmg/Applications
hdiutil create -volname "Dawck $VERSION" -srcfolder build/dmg -ov -format UDZO "build/Dawck-$VERSION.dmg"
echo "Built build/Dawck-$VERSION.dmg"
