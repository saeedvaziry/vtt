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

echo "=== Building ${APP_NAME} v${APP_VERSION} (${BUILD_NUMBER}, ${CONFIGURATION}) ==="
swift build -c "$CONFIGURATION" --package-path "$PROJECT_ROOT"

BIN_DIR="$(swift build -c "$CONFIGURATION" --package-path "$PROJECT_ROOT" --show-bin-path)"
EXECUTABLE="${BIN_DIR}/${APP_NAME}"
FRAMEWORK_SRC="${PROJECT_ROOT}/Vendor/CTranscribe.xcframework/macos-arm64/CTranscribe.framework"

rm -rf "$APP_BUNDLE"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Frameworks" "${APP_BUNDLE}/Contents/Resources"

cp "$EXECUTABLE" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

# Embed CTranscribe.framework (Metal shaders embedded inside)
cp -R "$FRAMEWORK_SRC" "${APP_BUNDLE}/Contents/Frameworks/CTranscribe.framework"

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
</dict>
</plist>
EOF

# Sign inside-out: framework first, then app bundle.
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    codesign --force --sign - --timestamp=none "${APP_BUNDLE}/Contents/Frameworks/CTranscribe.framework"
    codesign --force --sign - --timestamp=none "$APP_BUNDLE"
else
    codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp \
        "${APP_BUNDLE}/Contents/Frameworks/CTranscribe.framework"
    codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp \
        --entitlements "$ENTITLEMENTS_PATH" "$APP_BUNDLE"
fi

echo "=== Built ${APP_BUNDLE} ==="
du -sh "$APP_BUNDLE" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" "${APP_BUNDLE}/Contents/Frameworks/CTranscribe.framework"
