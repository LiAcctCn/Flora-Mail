#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
CONFIGURATION="${1:-release}"
if [[ "$CONFIGURATION" != "release" && "$CONFIGURATION" != "debug" ]]; then
  echo "Usage: ./Scripts/build-app.sh [release|debug]" >&2
  exit 1
fi
ICON_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$PROJECT_DIR/Scripts/Info.plist")"
ICON_PATH="$PROJECT_DIR/Resources/$ICON_NAME"
if [[ ! -f "$ICON_PATH" ]]; then
  echo "Missing application icon: $ICON_PATH" >&2
  exit 1
fi
export CLANG_MODULE_CACHE_PATH="$PROJECT_DIR/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PROJECT_DIR/.build/ModuleCache"

# Prefer the full Xcode SDK when only Command Line Tools are selected.
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p)" == /Library/Developer/CommandLineTools && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$PROJECT_DIR/Scripts/Info.plist")"

# Swift Build can record the deployment target as the SDK, triggering legacy AppKit styles.
BUILD_ARGS=(--disable-sandbox --cache-path "$PROJECT_DIR/.build/cache" -c "$CONFIGURATION"
  --product FloraMail --sdk "$SDK_PATH"
  -Xlinker -platform_version -Xlinker macos -Xlinker "$MIN_OS" -Xlinker "$SDK_VERSION")
swift build "${BUILD_ARGS[@]}"
BINARY_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
BUILD_INFO="$(xcrun vtool -show-build "$BINARY_DIR/FloraMail")"
if ! awk -v min="$MIN_OS" -v sdk="$SDK_VERSION" '
    $1 == "minos" { foundMin++; if ($2 != min) exit 1 }
    $1 == "sdk"   { foundSDK++; if ($2 != sdk) exit 1 }
    END { if (!foundMin || !foundSDK) exit 1 }
  ' <<< "$BUILD_INFO"; then
  echo "Expected macOS $MIN_OS minimum and SDK $SDK_VERSION. Refusing to package this binary." >&2
  echo "$BUILD_INFO" >&2
  exit 1
fi
echo "Verified macOS minimum $MIN_OS and SDK $SDK_VERSION"

APP_PATH="$PROJECT_DIR/build/Flora Mail.app"
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
cp "$BINARY_DIR/FloraMail" "$APP_PATH/Contents/MacOS/FloraMail"
if [[ "$CONFIGURATION" == "release" ]]; then
  # Keep local debug paths out of the distributed app and preserve the original build.
  xcrun strip -S "$APP_PATH/Contents/MacOS/FloraMail"
fi
cp "$PROJECT_DIR/Scripts/Info.plist" "$APP_PATH/Contents/Info.plist"
cp "$ICON_PATH" "$APP_PATH/Contents/Resources/$ICON_NAME"
codesign --force --sign - "$APP_PATH"
echo "Built: $APP_PATH"
echo "Launch: open \"$APP_PATH\""
