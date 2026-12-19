#!/usr/bin/env bash
# Package VTT as a lightweight, standalone macOS .app bundle with embedded CTranscribe.framework.
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="VTT"
APP_BUNDLE="${PROJECT_ROOT}/dist/${APP_NAME}.app"
CONFIGURATION="${1:-release}"
APP_VERSION="${APP_VERSION:-1.0.0}"
APP_VERSION="${APP_VERSION#v}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
ENTITLEMENTS_PATH="${ENTITLEMENTS_PATH:-${PROJECT_ROOT}/packaging/entitlements.plist}"
SPARKLE_FEED_URL="${SPARKLE_FEED_URL:-https://github.com/saeedvaziry/vtt/releases/latest/download/appcast.xml}"
SPARKLE_PUBLIC_ED_KEY="${SPARKLE_PUBLIC_ED_KEY:-uzBAhF/3EOI+5moz4X2kNU1g5teSW3OuvTbheoVzER4=}"

echo "=== Building ${APP_NAME} v${APP_VERSION} (${BUILD_NUMBER}, ${CONFIGURATION}) ==="
swift build -c "$CONFIGURATION" --package-path "$PROJECT_ROOT"

BIN_DIR="$(swift build -c "$CONFIGURATION" --package-path "$PROJECT_ROOT" --show-bin-path)"
EXECUTABLE="${BIN_DIR}/${APP_NAME}"
FRAMEWORK_SRC="${PROJECT_ROOT}/Vendor/CTranscribe.xcframework/macos-arm64/CTranscribe.framework"
SPARKLE_SRC="${PROJECT_ROOT}/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"

if [[ ! -d "$SPARKLE_SRC" ]]; then
    echo "Missing Sparkle.framework at ${SPARKLE_SRC}" >&2
    exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Frameworks" "${APP_BUNDLE}/Contents/Resources"

cp "$EXECUTABLE" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

# Embed CTranscribe.framework (Metal shaders embedded inside) and Sparkle.framework
cp -R "$FRAMEWORK_SRC" "${APP_BUNDLE}/Contents/Frameworks/CTranscribe.framework"
cp -R "$SPARKLE_SRC" "${APP_BUNDLE}/Contents/Frameworks/Sparkle.framework"

# Copy the resource directories directly, without duplicating the SwiftPM bundle.
for resource in Sounds Icons; do
    if [[ -d "${PROJECT_ROOT}/Sources/VTTApp/Resources/${resource}" ]]; then
        cp -R "${PROJECT_ROOT}/Sources/VTTApp/Resources/${resource}" "${APP_BUNDLE}/Contents/Resources/"
    fi
done

# Copy app icon if present
ICON_SRC="${PROJECT_ROOT}/Sources/VTTApp/Resources/AppIcon.icns"
if [[ -f "$ICON_SRC" ]]; then
    cp "$ICON_SRC" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
fi

cat > "${APP_BUNDLE}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>VTT</string>
    <key>CFBundleIdentifier</key>
    <string>com.saeed.vtt</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>VTT</string>
    <key>CFBundleDisplayName</key>
    <string>VTT</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>VTT captures audio from your microphone while you hold the dictation hotkey to transcribe speech locally on your Mac.</string>
    <key>SUFeedURL</key>
    <string>${SPARKLE_FEED_URL}</string>
    <key>SUPublicEDKey</key>
    <string>${SPARKLE_PUBLIC_ED_KEY}</string>
    <key>SUEnableAutomaticChecks</key>
    <true/>
    <key>SUScheduledCheckInterval</key>
    <integer>86400</integer>
</dict>
</plist>
EOF

# Sign inside-out: nested frameworks/helpers first, then app bundle.
SPARKLE_FW="${APP_BUNDLE}/Contents/Frameworks/Sparkle.framework"
SPARKLE_VER="${SPARKLE_FW}/Versions/B"
sign_nested() {
    if [[ "$SIGN_IDENTITY" == "-" ]]; then
        codesign --force --sign - --timestamp=none "$1"
    else
        codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp "$1"
    fi
}

sign_nested "${SPARKLE_VER}/XPCServices/Installer.xpc"
sign_nested "${SPARKLE_VER}/XPCServices/Downloader.xpc"
sign_nested "${SPARKLE_VER}/Autoupdate"
sign_nested "${SPARKLE_VER}/Updater.app"
sign_nested "$SPARKLE_FW"
sign_nested "${APP_BUNDLE}/Contents/Frameworks/CTranscribe.framework"

if [[ "$SIGN_IDENTITY" == "-" ]]; then
    codesign --force --sign - --timestamp=none "$APP_BUNDLE"
else
    codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp \
        --entitlements "$ENTITLEMENTS_PATH" "$APP_BUNDLE"
fi

echo "=== Built ${APP_BUNDLE} ==="
du -sh "$APP_BUNDLE" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" "${APP_BUNDLE}/Contents/Frameworks/CTranscribe.framework" "${APP_BUNDLE}/Contents/Frameworks/Sparkle.framework"
