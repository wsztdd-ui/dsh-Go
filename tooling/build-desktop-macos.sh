#!/usr/bin/env bash
# Builds the macOS ARM64 desktop app and packages it as a .zip (preserving .framework symlinks via ditto):
#   bash tooling/build-desktop-macos.sh
set -euo pipefail

NODE_VERSION="22.24.0"
NODE_TAR_SHA256="3c50870c74752340f1413be9b5005f1b1d71dbbe8e1a890a9425568614a75b5b"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_DIR="$REPO_DIR/app"
DIST_DIR="$REPO_DIR/dist"
CACHE_DIR="$REPO_DIR/tooling/.node-cache"
FLUTTER_BIN="${FLUTTER_BIN:-flutter}"

echo "[1/6] Cleaning previous macOS Release build..."
rm -rf "$APP_DIR/build/macos/Build/Products/Release"

echo "[2/6] Building Flutter macOS Release (arm64)..."
(
  cd "$APP_DIR"
  "$FLUTTER_BIN" pub get
  "$FLUTTER_BIN" build macos --release --no-pub
)

APP_BUNDLE="$APP_DIR/build/macos/Build/Products/Release/DSH Go.app"
if [ ! -d "$APP_BUNDLE" ]; then
  echo "Error: built app bundle not found at $APP_BUNDLE" >&2
  exit 1
fi

echo "[3/6] Downloading & verifying Node v$NODE_VERSION (darwin-arm64)..."
mkdir -p "$CACHE_DIR"
NODE_TAR="$CACHE_DIR/node-v$NODE_VERSION-darwin-arm64.tar.gz"
if [ ! -f "$NODE_TAR" ]; then
  curl -fsSL "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-darwin-arm64.tar.gz" -o "$NODE_TAR"
fi
ACTUAL_SHA256="$(shasum -a 256 "$NODE_TAR" | awk '{print $1}')"
if [ "$ACTUAL_SHA256" != "$NODE_TAR_SHA256" ]; then
  rm -f "$NODE_TAR"
  echo "Error: Node tarball SHA256 $ACTUAL_SHA256 != expected $NODE_TAR_SHA256" >&2
  exit 1
fi

EXTRACT_DIR="$(mktemp -d)"
trap 'rm -rf "$EXTRACT_DIR"' EXIT
tar -xzf "$NODE_TAR" -C "$EXTRACT_DIR"

NODE_DEST_DIR="$APP_BUNDLE/Contents/Resources/node"
mkdir -p "$NODE_DEST_DIR"
cp -f "$EXTRACT_DIR/node-v$NODE_VERSION-darwin-arm64/bin/node" "$NODE_DEST_DIR/node"
chmod +x "$NODE_DEST_DIR/node"

echo "[4/6] Verifying bundle contents..."
REQUIRED_PATHS=(
  "$APP_BUNDLE/Contents/MacOS/DSH Go"
  "$APP_BUNDLE/Contents/Frameworks/App.framework"
  "$APP_BUNDLE/Contents/Frameworks/FlutterMacOS.framework"
  "$APP_BUNDLE/Contents/Resources/node/node"
  "$APP_BUNDLE/Contents/Frameworks/App.framework/Resources/flutter_assets/assets/desktop/tray_icon.png"
  "$APP_BUNDLE/Contents/Frameworks/App.framework/Resources/flutter_assets/NativeAssetsManifest.json"
)
for p in "${REQUIRED_PATHS[@]}"; do
  if [ ! -e "$p" ]; then
    echo "Error: missing required bundle path: $p" >&2
    exit 1
  fi
done

echo "[5/6] Ad-hoc signing bundle for Apple Silicon..."
codesign --force --sign - "$NODE_DEST_DIR/node"
codesign --force --deep --sign - --entitlements "$APP_DIR/macos/Runner/Release.entitlements" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"
file "$APP_BUNDLE/Contents/MacOS/DSH Go"

echo "[6/6] Packaging zip with ditto..."
VERSION="$(sed -n 's/^version:[[:space:]]*\([0-9.]*\).*/\1/p' "$APP_DIR/pubspec.yaml" | head -n 1)"
mkdir -p "$DIST_DIR"
TARGET_ZIP="$DIST_DIR/dsh-go-macos-arm64-${VERSION}.zip"
rm -f "$TARGET_ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$TARGET_ZIP"
(
  cd "$DIST_DIR"
  shasum -a 256 "$(basename "$TARGET_ZIP")" > SHA256SUMS
)
echo "Built $TARGET_ZIP"
cat "$DIST_DIR/SHA256SUMS"
