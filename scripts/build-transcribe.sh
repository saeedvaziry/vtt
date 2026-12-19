#!/usr/bin/env bash
# Build arm64 macOS CTranscribe.xcframework with embedded Metal shaders
# from anomalyco/transcribe.cpp at the exact commit Hex pins.
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TRANSCRIBE_REF="e5570b1e4584eacfb075d245366dc22a940e0f6e"
SRC_DIR="${TRANSCRIBE_SRC:-/tmp/transcribe-cpp-src}"
BUILD_DIR="${PROJECT_ROOT}/.build/transcribe-arm64"
OUT_DIR="${PROJECT_ROOT}/Vendor"
XCFRAMEWORK="${OUT_DIR}/CTranscribe.xcframework"
FRAMEWORK_NAME="CTranscribe"
MACOS_MIN="${MACOS_MIN_OS_VERSION:-15.0}"

if [[ ! -d "$SRC_DIR" ]]; then
    git clone --depth 1 https://github.com/anomalyco/transcribe.cpp.git "$SRC_DIR"
    git -C "$SRC_DIR" fetch --depth 1 origin "$TRANSCRIBE_REF"
    git -C "$SRC_DIR" checkout "$TRANSCRIBE_REF"
fi

if command -v ninja >/dev/null 2>&1; then
    GENERATOR="Ninja"
else
    GENERATOR="Unix Makefiles"
fi

rm -rf "$BUILD_DIR" "$XCFRAMEWORK"
mkdir -p "$BUILD_DIR" "$OUT_DIR"

SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"

echo "=== Configure transcribe.cpp (arm64, Metal embedded, Release) ==="
cmake -B "$BUILD_DIR" -S "$SRC_DIR" -G "$GENERATOR" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_SYSROOT="$SDK_PATH" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOS_MIN" \
    -DTRANSCRIBE_BUILD_SHARED=OFF \
    -DTRANSCRIBE_BUILD_TESTS=OFF \
    -DTRANSCRIBE_BUILD_EXAMPLES=OFF \
    -DTRANSCRIBE_BUILD_TOOLS=OFF \
    -DTRANSCRIBE_INSTALL=OFF \
    -DTRANSCRIBE_USE_OPENMP=OFF \
    -DGGML_OPENMP=OFF \
    -DGGML_NATIVE=OFF \
    -DTRANSCRIBE_METAL=ON \
    -DGGML_METAL=ON \
    -DGGML_METAL_EMBED_LIBRARY=ON

echo "=== Build libtranscribe ==="
cmake --build "$BUILD_DIR" --target transcribe --config Release --parallel

echo "=== Link CTranscribe dylib ==="
FORCE_ARGS=()
while IFS= read -r a; do
    [[ -n "$a" ]] && FORCE_ARGS+=(-Wl,-force_load,"$a")
done < <(find "$BUILD_DIR" \( -name 'libtranscribe.a' -o -name 'libggml*.a' \) | sort)

DYLIB="${BUILD_DIR}/libCTranscribe.dylib"
xcrun -sdk macosx clang++ -dynamiclib \
    -isysroot "$SDK_PATH" \
    -arch arm64 \
    "-mmacosx-version-min=${MACOS_MIN}" \
    "${FORCE_ARGS[@]}" \
    -framework Foundation -framework Metal -framework MetalKit -framework Accelerate \
    -install_name "@rpath/${FRAMEWORK_NAME}.framework/Versions/Current/${FRAMEWORK_NAME}" \
    -o "$DYLIB"

strip -x "$DYLIB"

echo "=== Assemble ${FRAMEWORK_NAME}.framework ==="
FW="${BUILD_DIR}/fw/${FRAMEWORK_NAME}.framework"
mkdir -p "$FW/Versions/A/Headers" "$FW/Versions/A/Modules" "$FW/Versions/A/Resources"
ln -sf A "$FW/Versions/Current"
ln -sf Versions/Current/Headers "$FW/Headers"
ln -sf Versions/Current/Modules "$FW/Modules"
ln -sf Versions/Current/Resources "$FW/Resources"
ln -sf "Versions/Current/${FRAMEWORK_NAME}" "$FW/${FRAMEWORK_NAME}"

cp "$DYLIB" "$FW/Versions/A/${FRAMEWORK_NAME}"
cp "${SRC_DIR}/include/transcribe.h" "$FW/Versions/A/Headers/transcribe.h"
cp "${SRC_DIR}/include/transcribe/"*.h "$FW/Versions/A/Headers/"
/usr/bin/sed -i '' 's|#include "transcribe/|#include "|g' "$FW/Versions/A/Headers/"*.h

{
    echo "framework module ${FRAMEWORK_NAME} {"
    for h in "$FW/Versions/A/Headers/"*.h; do
        echo "    header \"$(basename "$h")\""
    done
    cat <<'EOF'

    link "c++"
    link "z"
    link framework "Accelerate"
    link framework "Metal"
    link framework "Foundation"

    export *
}
EOF
} > "$FW/Versions/A/Modules/module.modulemap"

cat > "$FW/Versions/A/Resources/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${FRAMEWORK_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>com.vtt.${FRAMEWORK_NAME}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${FRAMEWORK_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>MinimumOSVersion</key>
    <string>${MACOS_MIN}</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>MacOSX</string>
    </array>
    <key>DTPlatformName</key>
    <string>macosx</string>
    <key>DTSDKName</key>
    <string>macosx${MACOS_MIN}</string>
</dict>
</plist>
EOF

codesign --force --sign - --timestamp=none "$FW"

echo "=== Create xcframework ==="
xcodebuild -create-xcframework -framework "$FW" -output "$XCFRAMEWORK"

# Keep Vendor clean and report size
du -sh "$XCFRAMEWORK"
rm -rf "$BUILD_DIR"
