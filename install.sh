#!/bin/bash
# 编译并装成登录自启。装成带应用标识的 App（~/Applications），不能放桌面目录（launchd 从桌面启动会被系统隐私保护拦）。
# 必须是带 CFBundleIdentifier 的 .app：菜单栏管理器 Thaw 只能管理有应用标识的图标，裸的可执行文件会被它标成 stranded 而不显示。
set -euo pipefail
cd "$(dirname "$0")"
APP="$HOME/Applications/Claude Usage Bar.app"
BIN="$APP/Contents/MacOS/claude-usage-bar"
PLIST="$HOME/Library/LaunchAgents/local.claude-usage-bar.plist"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -target arm64-apple-macos13.0 main.swift -o "$BIN"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.claude-usage-bar</string>
  <key>CFBundleName</key><string>Claude Usage Bar</string>
  <key>CFBundleExecutable</key><string>claude-usage-bar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
P
# 用固定的本机签名证书签名（证书在小工具专用的钥匙串文件里，不在登录钥匙串）。
# 签名固定，系统给的「辅助功能」权限重装后才不会作废；ad-hoc 签名每次编译都变，权限每次都要重开。
KC="$HOME/Library/Application Support/claude-usage-bar/sign.keychain-db"
SIGNED=0
if [ -f "$KC" ]; then
  security unlock-keychain -p cub "$KC" 2>/dev/null || true
  ID=$(security find-identity -p codesigning "$KC" | awk '/Claude Usage Bar Local Signing/{print $2; exit}')
  if [ -n "$ID" ] && codesign -f -s "$ID" --keychain "$KC" -i local.claude-usage-bar "$APP" >/dev/null 2>&1; then SIGNED=1; fi
fi
[ "$SIGNED" = 1 ] || codesign -f -s - "$APP" >/dev/null 2>&1
rm -f "$HOME/.local/bin/claude-usage-bar"
cat > "$PLIST" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>local.claude-usage-bar</string>
  <key>ProgramArguments</key><array><string>$BIN</string></array>
  <key>RunAtLoad</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict></plist>
P
# 路径变了要重新加载；已加载的先卸掉再装
launchctl bootout "gui/$(id -u)/local.claude-usage-bar" >/dev/null 2>&1 || true
sleep 1
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "已安装并启动：$APP"
