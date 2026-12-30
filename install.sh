#!/bin/bash
# 编译并装成登录自启。装成带应用标识的 App（~/Applications），不能放桌面目录（launchd 从桌面启动会被系统隐私保护拦）。
set -euo pipefail
cd "$(dirname "$0")"
APP="$HOME/Applications/Purrcent.app"
BIN="$APP/Contents/MacOS/purrcent"
PLIST="$HOME/Library/LaunchAgents/local.purrcent.plist"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -target arm64-apple-macos13.0 main.swift -o "$BIN"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.purrcent</string>
  <key>CFBundleName</key><string>Purrcent</string>
  <key>CFBundleExecutable</key><string>purrcent</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
P
# 用固定的本机签名证书签名（证书在小工具专用的钥匙串文件里，不在登录钥匙串）。
# 签名固定，系统给的「辅助功能」权限重装后才不会作废；ad-hoc 签名每次编译都变，权限每次都要重开。
KC="$HOME/Library/Application Support/purrcent/sign.keychain-db"
SIGNED=0
if [ -f "$KC" ]; then
  security unlock-keychain -p cub "$KC" 2>/dev/null || true
  ID=$(security find-identity -p codesigning "$KC" | awk '/Purrcent Local Signing/{print $2; exit}')
  if [ -n "$ID" ] && codesign -f -s "$ID" --keychain "$KC" -i local.purrcent "$APP" >/dev/null 2>&1; then SIGNED=1; fi
fi
[ "$SIGNED" = 1 ] || codesign -f -s - "$APP" >/dev/null 2>&1
cat > "$PLIST" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>local.purrcent</string>
  <key>ProgramArguments</key><array><string>$BIN</string></array>
  <key>RunAtLoad</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict></plist>
P
# 路径变了要重新加载；已加载的先卸掉再装
launchctl bootout "gui/$(id -u)/local.purrcent" >/dev/null 2>&1 || true
sleep 1
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "已安装并启动：$APP"
