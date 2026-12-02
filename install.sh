#!/bin/bash
# Spark one-line installer:
#   curl -fsSL https://raw.githubusercontent.com/thatsyourbrain/spark/main/install.sh | bash
#
# Downloads the latest Spark release, puts it in Applications and opens it.
# Installing this way skips the "Apple could not verify" warning, because
# the download never gets the browser's quarantine flag.
set -euo pipefail

URL="https://github.com/thatsyourbrain/spark/releases/latest/download/Spark.zip"

major=$(sw_vers -productVersion | cut -d. -f1)
if [ "$major" -lt 26 ]; then
    echo "Spark needs macOS 26 (Tahoe) or newer. This Mac has macOS $(sw_vers -productVersion)."
    exit 1
fi

DEST="/Applications"
if [ ! -w "$DEST" ]; then
    DEST="$HOME/Applications"
    mkdir -p "$DEST"
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "✦ Downloading Spark…"
curl -fL --progress-bar "$URL" -o "$TMP/Spark.zip"
ditto -x -k "$TMP/Spark.zip" "$TMP"

echo "✦ Installing to $DEST…"
pkill -x Spark 2>/dev/null || true
sleep 0.5
rm -rf "$DEST/Spark.app"
ditto "$TMP/Spark.app" "$DEST/Spark.app"
xattr -dr com.apple.quarantine "$DEST/Spark.app" 2>/dev/null || true

echo "✦ Opening Spark…"
open "$DEST/Spark.app"
echo ""
echo "Done! Look for the brain icon in your menu bar, or press Option + Space."
