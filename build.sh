#!/bin/bash
# Builds "WhatsApp Big Sur.app" (universal: Intel + Apple Silicon, runs on macOS 11 Big Sur and newer).
# Needs only the Xcode Command Line Tools:  xcode-select --install
# Usage:  ./build.sh            → "build/WhatsApp Big Sur.app" + build/WhatsApp-Big-Sur.zip
#         ARCHS="x86_64" ./build.sh   (only one architecture, e.g. on an old toolchain)
set -euo pipefail
cd "$(dirname "$0")"

APP="WhatsApp Big Sur"      # bundle / display name
EXE=WhatsAppBigSur          # executable inside the bundle (CFBundleExecutable)
ZIP=WhatsApp-Big-Sur.zip
MIN_OS=11.0
ARCHS="${ARCHS:-x86_64 arm64}"
OUT=build
BUNDLE="$OUT/$APP.app"

rm -rf "$OUT"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"

SDK="$(xcrun --sdk macosx --show-sdk-path)"
echo "SDK: $SDK"
swiftc --version

BINARIES=()
for ARCH in $ARCHS; do
  echo "==> Compiling $ARCH (minimum macOS $MIN_OS)"
  swiftc -O -swift-version 5 \
    -sdk "$SDK" \
    -target "$ARCH-apple-macos$MIN_OS" \
    -framework Cocoa -framework WebKit -framework UserNotifications \
    Sources/*.swift \
    -o "$OUT/$EXE-$ARCH"
  BINARIES+=("$OUT/$EXE-$ARCH")
done

lipo -create "${BINARIES[@]}" -output "$BUNDLE/Contents/MacOS/$EXE"
rm -f "${BINARIES[@]}"

cp Resources/Info.plist "$BUNDLE/Contents/Info.plist"
printf 'APPL????' > "$BUNDLE/Contents/PkgInfo"
cp Resources/*.js "$BUNDLE/Contents/Resources/"
cp Resources/AppIcon.icns "$BUNDLE/Contents/Resources/AppIcon.icns"

# Version from git (if available)
if git rev-parse --short HEAD >/dev/null 2>&1; then
  BUILD_NO="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NO" "$BUNDLE/Contents/Info.plist"
fi

plutil -lint "$BUNDLE/Contents/Info.plist"

# Ad-hoc signature (required on Apple Silicon, keeps Gatekeeper/notifications happy)
codesign --force --deep --sign - --timestamp=none "$BUNDLE"
codesign --verify --verbose "$BUNDLE"

echo "==> Architectures / minimum OS"
lipo -info "$BUNDLE/Contents/MacOS/$EXE"
otool -l "$BUNDLE/Contents/MacOS/$EXE" | grep -A3 LC_BUILD_VERSION | grep -E "minos|platform" || true

ditto -c -k --sequesterRsrc --keepParent "$BUNDLE" "$OUT/$ZIP"
echo "==> Done: $BUNDLE  and  $OUT/$ZIP"
