#!/bin/bash
# Build Jot.app (Apple Silicon + Intel) into ./build
#   ./build.sh            build
#   ./build.sh --install  build, copy to /Applications, launch
#   ./build.sh --dmg      build, then make build/Jot-<version>.dmg for GitHub Releases
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Jot.app
MIN=14.0
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
FRAMEWORKS=(-framework AppKit -framework Carbon -framework ServiceManagement -framework CoreSpotlight -framework UserNotifications)
mkdir -p build

# App icon (redrawn only when the drawing code changes)
ICON=build/AppIcon.icns
if [[ ! -f $ICON || tools/make-icon.swift -nt $ICON ]]; then
  swiftc -O tools/make-icon.swift -o build/make-icon
  rm -rf build/AppIcon.iconset
  build/make-icon build/AppIcon.iconset >/dev/null
  iconutil -c icns build/AppIcon.iconset -o "$ICON"
fi

# Compile for both architectures and merge into one universal binary
for ARCH in arm64 x86_64; do
  swiftc -O -wmo -target "$ARCH-apple-macos$MIN" Sources/*.swift -o "build/Jot-$ARCH" "${FRAMEWORKS[@]}"
done
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create build/Jot-arm64 build/Jot-x86_64 -output "$APP/Contents/MacOS/Jot"
cp Info.plist "$APP/Contents/"
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null 2>&1
echo "Built $APP (v$VERSION, $(lipo -archs "$APP/Contents/MacOS/Jot"))"

case "${1:-}" in
  --install)
    pkill -x Jot 2>/dev/null && sleep 0.5 || true
    rm -rf /Applications/Jot.app
    cp -R "$APP" /Applications/
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Jot.app >/dev/null 2>&1 || true
    open /Applications/Jot.app
    echo "Installed to /Applications/Jot.app"
    ;;
  --dmg)
    DMG="build/Jot-$VERSION.dmg"
    STAGE=build/dmg
    rm -rf "$STAGE" "$DMG"
    mkdir -p "$STAGE"
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"   # drag-to-install
    hdiutil create -volname "Jot $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
    rm -rf "$STAGE"
    echo "Created $DMG"
    ;;
esac
