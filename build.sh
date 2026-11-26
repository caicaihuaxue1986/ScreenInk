#!/bin/zsh
# 构建 幕笔 ScreenInk.app（仅依赖 Command Line Tools）
set -e
cd "$(dirname "$0")"

APP="ScreenInk.app"
BIN="$APP/Contents/MacOS/ScreenInk"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"

echo "→ 编译 Swift 源码…"
swiftc -O -swift-version 5 \
  -target arm64-apple-macos14.0 \
  -framework AppKit -framework ScreenCaptureKit -framework Carbon \
  Sources/*.swift \
  -o "$BIN"

if [ -f Assets/AppIcon.icns ]; then
  cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

echo "→ 签名（ad-hoc）…"
codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1 || true

echo "✓ 构建完成: $(pwd)/$APP"
