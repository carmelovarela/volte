#!/bin/zsh
# Builds a Release copy of Volte and zips it as dist/Volte.zip, ready to attach to a GitHub release.
set -euo pipefail
cd "$(dirname "$0")/.."
rm -rf build/Release-dist dist
xcodebuild -project Volte.xcodeproj -scheme Volte -configuration Release -derivedDataPath build/Release-dist -allowProvisioningUpdates build -quiet
APP=build/Release-dist/Build/Products/Release/Volte.app
codesign --verify --deep --strict "$APP"
mkdir -p dist
ditto -c -k --sequesterRsrc --keepParent "$APP" dist/Volte.zip
echo "Built dist/Volte.zip ($(du -h dist/Volte.zip | cut -f1)), version $(defaults read "$PWD/$APP/Contents/Info" CFBundleShortVersionString)"
