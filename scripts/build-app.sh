#!/bin/bash
# 构建 HDRToggle.app · Build HDRToggle.app
#   ./scripts/build-app.sh             # 本机架构 · native architecture
#   UNIVERSAL=1 ./scripts/build-app.sh # arm64 + x86_64
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d /tmp/hdrtoggle-build.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

FLAGS=(-O -framework Cocoa -framework CoreGraphics)
if [ "${UNIVERSAL:-0}" = "1" ]; then
    swiftc -target arm64-apple-macos12.0 "${FLAGS[@]}" -o "$TMP/HDRToggle-arm64" "$ROOT/Sources/main.swift"
    swiftc -target x86_64-apple-macos12.0 "${FLAGS[@]}" -o "$TMP/HDRToggle-x86_64" "$ROOT/Sources/main.swift"
    lipo -create "$TMP/HDRToggle-arm64" "$TMP/HDRToggle-x86_64" -output "$TMP/HDRToggle"
else
    # 必须显式指定 target：不给 -target 时 swiftc 会拿 SDK 的当前版本当 minos，
    # 结果 LC_BUILD_VERSION minos 可能高于本机系统版本。dyld 照样能跑，
    # 但 LaunchServices 会判定「与系统不兼容」，图标变成带禁止标记的占位图。
    swiftc -target "$(uname -m)-apple-macos12.0" "${FLAGS[@]}" -o "$TMP/HDRToggle" "$ROOT/Sources/main.swift"
fi

APP="$TMP/HDRToggle.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$TMP/HDRToggle" "$APP/Contents/MacOS/HDRToggle"
chmod 755 "$APP/Contents/MacOS/HDRToggle"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/scripts/hdr.py" "$ROOT/scripts/screen_power.py" "$APP/Contents/Resources/"
chmod 755 "$APP/Contents/Resources/hdr.py" "$APP/Contents/Resources/screen_power.py"

# 本地 ad-hoc 签名；对外分发需要 Developer ID 与公证 · ad-hoc signed locally
codesign --force --deep --sign - "$APP" >/dev/null

mkdir -p "$ROOT/build"
rm -rf "$ROOT/build/HDRToggle.app"
ditto "$APP" "$ROOT/build/HDRToggle.app"
xattr -cr "$ROOT/build/HDRToggle.app" 2>/dev/null || true
find "$ROOT/build/HDRToggle.app" -name '._*' -delete 2>/dev/null || true
find "$ROOT/build/HDRToggle.app" -name '.__*' -delete 2>/dev/null || true

echo "构建完成 · Built: $ROOT/build/HDRToggle.app"
