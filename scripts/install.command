#!/bin/bash
# HDRToggle 一键安装脚本 · One-click installer
# 双击运行：把同目录（或 ../build）的 HDRToggle.app 装进「应用程序」，
# 清除隔离属性，写入开机自启 LaunchAgent，并配置「显示器休眠」免密规则。
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
if [ -d "$DIR/HDRToggle.app" ]; then
    SRC="$DIR/HDRToggle.app"
elif [ -d "$DIR/../build/HDRToggle.app" ]; then
    SRC="$DIR/../build/HDRToggle.app"
else
    SRC=""
fi
LABEL="local.zhuyi.hdrtoggle"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
RULE_FILE="/etc/sudoers.d/hdrtoggle"
RULE_LINE="$(whoami) ALL=(root) NOPASSWD: /usr/bin/pmset displaysleepnow"

pause() {
    if [ -t 0 ]; then
        echo
        read -n 1 -s -r -p "按任意键关闭窗口 · Press any key to close..." || true
        echo
    fi
}

trap 'echo; echo "❌ 安装中断，请重试；如果反复失败，可以把上面的报错截图反馈到 GitHub Issues。"; pause; exit 1' ERR

echo "=============================================="
echo "  HDRToggle 安装程序 · Installer"
echo "=============================================="
echo

if [ -z "$SRC" ] || [ ! -d "$SRC" ]; then
    echo "❌ 没找到 HDRToggle.app。"
    echo "   请确认 zip 已完整解压，并且 install.command 和 HDRToggle.app 在同一个文件夹里。"
    echo "   HDRToggle.app not found next to this script — please re-extract the zip."
    pause
    exit 1
fi

if [ -w /Applications ]; then
    DEST="/Applications/HDRToggle.app"
else
    DEST="$HOME/Applications/HDRToggle.app"
    mkdir -p "$HOME/Applications"
fi

echo "→ 退出旧版本（如果有）… · Quitting any running copy..."
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
pkill -9 -f "Contents/MacOS/HDRToggle" 2>/dev/null || true
sleep 1

echo "→ 安装到 $DEST … · Installing..."
rm -rf "$DEST"
ditto "$SRC" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
codesign --force --deep --sign - "$DEST" >/dev/null 2>&1 || true

echo "→ 配置开机自启… · Setting up launch at login..."
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$DEST/Contents/MacOS/HDRToggle</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>10</integer>
    <key>ProcessType</key>
    <string>Interactive</string>
    <key>LSUIElement</key>
    <true/>
    <key>StandardErrorPath</key>
    <string>/tmp/hdrapp_stderr.log</string>
</dict>
</plist>
PLISTEOF

if [ -f "$RULE_FILE" ] && grep -qF "$RULE_LINE" "$RULE_FILE" 2>/dev/null; then
    echo "→ 「显示器休眠」免密规则已存在 · sudoers rule already present"
else
    echo "→ 配置「显示器休眠」免密规则（需要输入一次管理员密码）…"
    echo "   · One sudo rule is needed for the display-sleep shortcut; enter your admin password once."
    echo
    printf '%s\n' "$RULE_LINE" | sudo tee "$RULE_FILE" >/dev/null
    sudo chmod 440 "$RULE_FILE"
    if ! sudo /usr/sbin/visudo -cf "$RULE_FILE" >/dev/null 2>&1; then
        echo "⚠️ 免密规则校验失败，已移除；右键「显示器休眠」暂不可用（其它功能不受影响）。"
        sudo rm -f "$RULE_FILE"
    fi
    echo
fi

launchctl bootstrap "gui/$(id -u)" "$PLIST"
sleep 1

echo
echo "✅ 安装完成：$DEST"
echo "   菜单栏上应该已经出现「HDR ● ○」和「副屏 ●」两个图标。"
echo "   Installed. The HDR and secondary-display icons should appear in the menu bar."
pause
