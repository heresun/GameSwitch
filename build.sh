#!/bin/bash
# 一键编译并打包成 .app
set -euo pipefail

cd "$(dirname "$0")"

echo "==> 编译 (release)"
swift build -c release --scratch-path .build

APP="build/GameSwitch.app"

echo "==> 打包 $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/GameSwitch" "$APP/Contents/MacOS/GameSwitch"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
chmod +x "$APP/Contents/MacOS/GameSwitch"

echo "==> 临时签名 (ad-hoc)"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

echo "==> 完成: $(pwd)/$APP"
echo "    启动: open \"$(pwd)/$APP\""
