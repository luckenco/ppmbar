#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="AranetMonitor"
DISPLAY_NAME="Aranet Monitor"
BUILD_DIR="$ROOT_DIR/build"
BUNDLE_DIR="$BUILD_DIR/${APP_NAME}.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

VERSION="${VERSION:-0.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
UNIVERSAL="${UNIVERSAL:-0}"
CREATE_DMG="${CREATE_DMG:-0}"
DMG_ONLY="${DMG_ONLY:-0}"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --universal)
            UNIVERSAL=1
            shift
            ;;
        --dmg)
            CREATE_DMG=1
            shift
            ;;
        --dmg-only)
            CREATE_DMG=1
            DMG_ONLY=1
            shift
            ;;
        --version)
            VERSION="${2:?--version requires a value}"
            shift 2
            ;;
        --build-number)
            BUILD_NUMBER="${2:?--build-number requires a value}"
            shift 2
            ;;
        -h|--help)
            cat <<'EOF'
Usage: ./build.sh [--universal] [--dmg | --dmg-only] [--version X.Y.Z] [--build-number N]

Options:
  --universal         Build arm64 + x86_64 universal binary
  --dmg               Also package build/AranetMonitor-<version>.dmg
  --dmg-only          Package existing build/AranetMonitor.app into DMG (preserves stapled ticket)
  --version X.Y.Z     CFBundleShortVersionString (default: 0.1.0)
  --build-number N    CFBundleVersion (default: 1)

Environment variables:
  CODESIGN_IDENTITY   Signing identity (default: "-" for ad-hoc signing)
  VERSION             CFBundleShortVersionString (default: 0.1.0)
  BUILD_NUMBER        CFBundleVersion (default: 1)
  UNIVERSAL           Set to 1 for arm64 + x86_64 universal build
  CREATE_DMG          Set to 1 to also package a .dmg in build/
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]]; then
    echo "Invalid version '$VERSION' (expected semver like 0.1.0 or 0.1.0-rc.1)" >&2
    exit 1
fi

if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
    echo "Invalid build number '$BUILD_NUMBER' (expected integer)" >&2
    exit 1
fi

cd "$ROOT_DIR"

if [[ "$DMG_ONLY" != "1" ]]; then
    BUILD_ARGS=(-c release)
    if [[ "$UNIVERSAL" == "1" ]]; then
        echo "Building universal (arm64 + x86_64) release binary..."
        BUILD_ARGS+=(--arch arm64 --arch x86_64)
    else
        echo "Building release binary..."
    fi

    swift build "${BUILD_ARGS[@]}"
    BIN_PATH="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)/$APP_NAME"

    rm -rf "$BUNDLE_DIR"
    mkdir -p "$MACOS_DIR"
    cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
    cp "$ROOT_DIR/packaging/Info.plist" "$CONTENTS_DIR/Info.plist"

    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$CONTENTS_DIR/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$CONTENTS_DIR/Info.plist"

    if [[ -f "$ROOT_DIR/packaging/AppIcon.icns" ]]; then
        mkdir -p "$RESOURCES_DIR"
        cp "$ROOT_DIR/packaging/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
        /usr/libexec/PlistBuddy -c "Set :CFBundleIconFile AppIcon" "$CONTENTS_DIR/Info.plist" 2>/dev/null \
            || /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$CONTENTS_DIR/Info.plist"
    fi

    xattr -cr "$BUNDLE_DIR"

    if [[ "$CODESIGN_IDENTITY" == "-" ]]; then
        codesign --force --sign - "$BUNDLE_DIR"
    else
        codesign --force --options runtime --timestamp --sign "$CODESIGN_IDENTITY" "$BUNDLE_DIR"
        codesign --verify --strict --verbose=2 "$BUNDLE_DIR"
    fi

    echo "Built $BUNDLE_DIR (version $VERSION, build $BUILD_NUMBER)"
fi

if [[ "$CREATE_DMG" == "1" ]]; then
    if [[ ! -d "$BUNDLE_DIR" ]]; then
        echo "Missing $BUNDLE_DIR; build the app first." >&2
        exit 1
    fi

    DMG_PATH="$BUILD_DIR/${APP_NAME}-${VERSION}.dmg"
    STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/aranet-monitor-dmg.XXXXXX")"
    trap 'rm -rf "$STAGE_DIR"' EXIT

    ditto "$BUNDLE_DIR" "$STAGE_DIR/${APP_NAME}.app"
    ln -s /Applications "$STAGE_DIR/Applications"

    rm -f "$DMG_PATH"
    for attempt in 1 2 3; do
        if hdiutil create \
            -volname "$DISPLAY_NAME" \
            -srcfolder "$STAGE_DIR" \
            -ov \
            -format UDZO \
            "$DMG_PATH"; then
            break
        fi
        if [[ "$attempt" -eq 3 ]]; then
            echo "hdiutil create failed after 3 attempts" >&2
            exit 1
        fi
        echo "hdiutil create failed (attempt $attempt/3); retrying..." >&2
        rm -f "$DMG_PATH"
        sleep 2
    done

    if [[ "$CODESIGN_IDENTITY" != "-" ]]; then
        codesign --force --timestamp --sign "$CODESIGN_IDENTITY" "$DMG_PATH"
        codesign --verify --verbose=2 "$DMG_PATH"
    fi

    echo "Packaged $DMG_PATH"
else
    echo "Run with: open \"$BUNDLE_DIR\""
fi
