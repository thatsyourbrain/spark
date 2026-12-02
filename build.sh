#!/bin/zsh
# Spark build script.
#
#   ./build.sh            Build, install to /Applications and launch (for development).
#   ./build.sh release    Build a universal (Apple Silicon + Intel) app and package
#                         dist/Spark.dmg and dist/Spark.zip for a GitHub release.
set -euo pipefail

cd "$(dirname "$0")"
MODE="${1:-install}"
APP="build/Spark.app"

package_app() {   # $1 = path to the Spark binary
    rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
    cp "$1" "$APP/Contents/MacOS/Spark"
    cp Resources/Info.plist "$APP/Contents/Info.plist"
    cp Resources/AppIcon.icns Resources/Logo.png "$APP/Contents/Resources/"
    cp -R Resources/Sounds "$APP/Contents/Resources/Sounds"
    printf "APPL????" > "$APP/Contents/PkgInfo"
    # An ad-hoc signature gives the bundle a stable identity (needed for notifications).
    codesign --force --deep --sign - "$APP"
}

if [[ "$MODE" == "release" ]]; then
    VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
    echo "→ Building Spark $VERSION for Apple Silicon…"
    swift build -c release --triple arm64-apple-macosx26.0
    echo "→ Building Spark $VERSION for Intel…"
    swift build -c release --triple x86_64-apple-macosx26.0

    echo "→ Merging into a universal binary…"
    mkdir -p build
    lipo -create \
        "$(swift build -c release --triple arm64-apple-macosx26.0 --show-bin-path)/Spark" \
        "$(swift build -c release --triple x86_64-apple-macosx26.0 --show-bin-path)/Spark" \
        -output build/Spark-universal
    package_app build/Spark-universal
    echo "   architectures: $(lipo -archs "$APP/Contents/MacOS/Spark")"

    rm -rf dist && mkdir -p dist
    echo "→ Creating dist/Spark.zip…"
    ditto -c -k --sequesterRsrc --keepParent "$APP" dist/Spark.zip

    echo "→ Creating dist/Spark.dmg…"
    STAGE=$(mktemp -d)
    ditto "$APP" "$STAGE/Spark.app"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -volname "Spark" -srcfolder "$STAGE" -ov -format UDZO dist/Spark.dmg >/dev/null
    rm -rf "$STAGE"

    echo "✓ Release ready:"
    ls -lh dist
    exit 0
fi

echo "→ Building…"
swift build -c release
package_app "$(swift build -c release --show-bin-path)/Spark"

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
INSTALL="/Applications/Spark.app"

echo "→ Installing to $INSTALL…"
pkill -x Spark 2>/dev/null || true
sleep 0.3
rm -rf "$INSTALL"
ditto "$APP" "$INSTALL"
touch "$INSTALL"

# Only the installed copy should be known to macOS (Spotlight, Dock, notification icon).
"$LSREGISTER" -u "$APP" 2>/dev/null || true
"$LSREGISTER" -f "$INSTALL"

echo "→ Launching…"
open "$INSTALL"
echo "✓ Spark is installed and running in the menu bar (⌥Space)."
