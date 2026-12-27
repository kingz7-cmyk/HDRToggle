# HDR Toggle · 双屏 HDR 与副屏控制

一个常驻 macOS 菜单栏的小工具：**一键切换两块屏的 HDR，控制副屏（DDC/CI）电源开关（只有一块屏时，就是控制这块屏本身），并让两块屏一起进入显示器休眠。**

*A tiny menu-bar utility for macOS: **toggle HDR on each display with one click, switch the secondary monitor's power on/off over DDC/CI (or your only display when there is just one), and put both displays to sleep together.***

它由两个菜单栏图标组成：「HDR ● ○」和「副屏 ●」（单屏时不显示文字，只显示一个显示器图标）。所有状态只在点击图标或显示器插拔/切换时读取，不做后台轮询。

*It adds two menu-bar items — "HDR ● ○" and "副屏 ●" (shown as a display icon only when there is a single display). Status is read only on click or when displays change; there is no background polling.*

## 功能 · Features

### 「HDR ● ○」—— 双屏 HDR 开关 · HDR icon

- 左边圆点 = 左屏，右边圆点 = 右屏（按屏幕位置从左到右排序）；● 绿色 = 开，○ 灰色 = 关。
  *Left dot = left display, right dot = right display (sorted left to right); ● green = on, ○ gray = off.*
- **左键点一下 → 切换左屏 HDR；右键点一下 → 切换右屏 HDR。** 只检测到一块屏时，左键/右键都切换这块屏。
  *Left-click toggles HDR on the left display; right-click toggles it on the right display. With a single display, either click toggles that one.*
- 鼠标悬停可看到两块屏分别是开还是关。
  *Hover to see the HDR state of both displays.*
- 不后台轮询：只在点击图标、或插拔/切换显示器时才读取状态。
  *No background polling: state is read only on click or when displays are attached/changed.*

### 「副屏 ● / 副屏 ○」—— 副屏电源与显示器休眠 · Secondary display power & display sleep

- 双屏时图标是「副屏 ● / 副屏 ○」；只有一块屏时不再显示文字，只显示一个显示器图标（状态在悬停提示里看），这块屏本身就是开关对象。
  *With two displays the item reads "副屏 ● / 副屏 ○"; with a single display it shows only a display icon (state is in the tooltip) and controls that display.*
- 双屏时：● = 目标屏幕当前开着，○ = 当前是待机；单屏：悬停提示里显示「开 / 待机 / 未知」。
  *With two displays: ● = target display is on, ○ = standby; with one display the tooltip shows on / standby / unknown.*
- **左键点一下 → 目标屏幕开 / 关**（DDC/CI，VCP 0xD6：关默认发 0x04，开 = 0x01）。双屏时目标是副屏，单屏时就是当前这块屏。双屏处理中显示「副屏 ⋯」，单屏显示「⋯」；失败显示「副屏 ✗」或「✗」2 秒。
  *Left-click toggles the target display's power (DDC/CI; VCP 0xD6: off defaults to 0x04, on = 0x01). The target is the secondary display when two are connected, or the only display otherwise. Shows "副屏 ⋯" while working (or "⋯" on a single display); shows "副屏 ✗" / "✗" for 2 seconds on failure.*
- **双屏时按住 Option 再左键 → 切换要控制哪块屏**：在所有能响应 DDC 的屏幕之间轮换，选择会记住；悬停提示里会显示「当前控制：屏幕名」。自动判断不准（同型号双屏、扩展坞、KVM）时用它手动指定。
  *With two displays, Option+left-click cycles which display is controlled among all DDC-responsive displays; the choice is remembered and shown in the tooltip ("当前控制：…"). Use it when auto-detection is ambiguous (identical monitors, docks, KVMs).*
- **右键点一下 → 两块屏一起「显示器休眠」**（`/usr/bin/pmset displaysleepnow`）。按下后图标立刻变橙色倒计时：休眠 2 → 休眠 1 → 休眠中，然后才真正睡下去；倒计时期间再点一下图标 = 取消（显示「已取消」）；失败（例如免密规则被删）显示红色「休眠 ✗」2 秒。动一下键盘或鼠标，屏幕就回来。
  *Right-click puts both displays to sleep (`/usr/bin/pmset displaysleepnow`). An orange countdown runs on the icon: 休眠 2 → 休眠 1 → 休眠中, then the displays actually sleep. Click again during the countdown to cancel ("已取消"). Failure (e.g. missing sudo rule) shows a red "休眠 ✗" for 2 seconds. Any keyboard/mouse input wakes them.*
- 日志：`/tmp/hdrapp_stderr.log`，每次点击都会记一行，方便排查“到底按没按上”。
  *Log: `/tmp/hdrapp_stderr.log` — one line per click for troubleshooting.*

## 工作原理 · How it works

- **HDR**：调用 macOS 私有 SkyLight 框架的 `CoreDisplay_Display_SetHDRModeEnabled` / `CoreDisplay_Display_IsHDRModeEnabled`，效果等同于「系统设置 → 显示器 → 高动态范围」开关。
  *HDR: calls the private SkyLight functions `CoreDisplay_Display_SetHDRModeEnabled` / `IsHDRModeEnabled` — the same switch as System Settings → Displays → High Dynamic Range.*
- **副屏 / 屏幕电源**：通过 SkyLight 的 `IOAVServiceCreateWithService` / `IOAVServiceReadI2C` / `IOAVServiceWriteI2C` 收发 DDC/CI 指令。目标屏按三级确定：① Option+左键手动指定（记住选择）→ ② 按屏幕排列取副屏（非主屏；单屏时取当前屏），用 EDID 厂商/型号/序列号与系统显示器列表匹配 → ③ 都匹配不上时，实际探测每路 DDC 服务，能响应 VCP `0xD6` 且不是主屏的就作为目标。不依赖端口顺序，也不限显示器品牌。
  *Display power: speaks DDC/CI through SkyLight's `IOAVService*` I²C functions. The target is resolved in three tiers: (1) manual choice via Option+click (remembered) → (2) the secondary display by arrangement (or the only display), matched by EDID vendor/product/serial against the system display list → (3) if that fails, each DDC service is actually probed and the first non-main service answering VCP `0xD6` is used. Independent of port order and not limited to any brand.*
- **电源指令兼容**：关机先发标准 DPMS Off `0x04`，读回仍是开时依次尝试 Standby `0x02`、Suspend `0x03`；开机 `0x01` 间隔约 0.5 秒最多重试 3 次；回复帧校验长度/功能码/异或和。有些显示器能写不能读，状态会按 EDID 记在本地用于显示。
  *Power command compatibility: off sends standard DPMS Off `0x04`, then falls back to Standby `0x02` and Suspend `0x03` if the readback still says on; wake retries `0x01` up to 3 times at ~0.5 s intervals; replies are validated (feature code and XOR checksum). Some monitors accept writes but cannot be read back — the last known state is stored locally per EDID.*
- **显示器休眠**：执行 `sudo -n /usr/bin/pmset displaysleepnow`，依赖 `/etc/sudoers.d/hdrtoggle` 中只针对这一条命令的免密规则。
  *Display sleep: runs `sudo -n /usr/bin/pmset displaysleepnow`, allowed without a password by a single-command rule in `/etc/sudoers.d/hdrtoggle`.*
- 只用系统自带接口，不联网、不上报、不需要辅助功能权限。
  *Uses only built-in system interfaces — no network, no telemetry, no Accessibility permission.*

## 安装 · Installation

Release 里的 `HDRToggle.zip` 解压后是一个 `HDRToggle` 文件夹，里面是 `HDRToggle.app` 和 `install.command`。

*The `HDRToggle.zip` release unzips into a `HDRToggle` folder containing `HDRToggle.app` and `install.command`.*

### 方式 A：双击脚本一键安装（推荐）· Option A: One-click installer script (recommended)

1. 解压 `HDRToggle.zip` 后，双击 `install.command`。
   *Unzip `HDRToggle.zip`, then double-click `install.command`.*
2. **弹出来的终端窗口是什么？** 不是让你敲命令，它只是安装进度显示。脚本会依次完成：退出旧版本 → 把 `HDRToggle.app` 装进 `/Applications`（没有写入权限时自动改到 `~/Applications`）→ 清除隔离属性并重新 ad-hoc 签名 → 写入开机自启配置（`~/Library/LaunchAgents/local.zhuyi.hdrtoggle.plist`，带 KeepAlive）→ 配置「显示器休眠」免密规则 → 启动应用。看到「✅ 安装完成」后按任意键关闭窗口即可。
   *What is that Terminal window? It's just a progress display — you don't type commands. It quits any old copy, installs `HDRToggle.app` into `/Applications` (or `~/Applications`), clears quarantine and re-signs, writes the launch-at-login LaunchAgent (with KeepAlive), sets up the display-sleep sudo rule, and starts the app. Press any key when you see "✅ 安装完成".*
3. **唯一需要输入密码的一步**：写入 `/etc/sudoers.d/hdrtoggle` 时，系统会提示输入一次管理员密码。这条规则只允许免密执行 `/usr/bin/pmset displaysleepnow` 这一条命令，用于右键「显示器休眠」。
   *The only password prompt: writing `/etc/sudoers.d/hdrtoggle` asks for your admin password once. That rule only allows `/usr/bin/pmset displaysleepnow` without a password, for the right-click "display sleep" shortcut.*
4. **如果 `install.command` 被拦截**（提示「无法打开，因为来自身份不明的开发者」或「无法验证开发者」）：
   - **macOS 13 / 14**：在 `install.command` 上**右键 → 打开**，弹窗里再点「打开」；
   - **macOS 15 及以上**：如果右键打不开，去 **系统设置 → 隐私与安全性**，拉到页面底部找到被阻止的提示，点「仍要打开」，然后重新双击 `install.command`；
   - 也可以在终端里执行 `chmod +x install.command && xattr -d com.apple.quarantine install.command` 后重试。
   *If `install.command` is blocked ("unidentified developer"): right-click → Open (then Open again) on macOS 13/14; on macOS 15+ use System Settings → Privacy & Security → Open Anyway; or run `chmod +x install.command && xattr -d com.apple.quarantine install.command` in Terminal.*
5. 如果窗口提示找不到 `HDRToggle.app`，说明解压不完整，或 `install.command` 和 `HDRToggle.app` 不在同一个文件夹里——请把 zip 整个重新解压一次，不要在压缩包预览里直接双击运行。
   *If it says `HDRToggle.app` not found, re-extract the whole zip; both files must sit in the same folder.*

### 方式 B：手动安装 · Option B: Manual install

1. 把 `HDRToggle.app` 拖进「应用程序」（`/Applications`）。
   *Drag `HDRToggle.app` into `/Applications`.*
2. 首次打开会被 Gatekeeper 拦截（应用是 ad-hoc 签名，未做 Apple 公证）：
   - **macOS 13 / 14**：在应用上**右键 → 打开**，弹窗里再点「打开」；
   - **macOS 15 及以上**：打开 **系统设置 → 隐私与安全性**，拉到页面底部找到被阻止的提示，点「仍要打开」，按提示验证指纹或密码；
   - 或者执行：`xattr -d com.apple.quarantine /Applications/HDRToggle.app`。
   *First launch is blocked by Gatekeeper (ad-hoc signed, not notarized): right-click → Open on macOS 13/14; on macOS 15+ use System Settings → Privacy & Security → Open Anyway; or run `xattr -d com.apple.quarantine /Applications/HDRToggle.app`.*
3. 手动安装**不会**配置开机自启和 KeepAlive，右键「显示器休眠」也会因为缺少免密规则而显示「休眠 ✗」。需要的话执行一次：

```bash
echo "$USER ALL=(root) NOPASSWD: /usr/bin/pmset displaysleepnow" | sudo tee /etc/sudoers.d/hdrtoggle >/dev/null
sudo chmod 440 /etc/sudoers.d/hdrtoggle
```

*Manual install doesn't set up launch at login, KeepAlive or the sudo rule (right-click sleep will show "休眠 ✗"). Run the two commands above once if you want display sleep to work.*

### 方式 C：源码编译安装 · Option C: Build from source

```bash
git clone https://github.com/kingz7-cmyk/HDRToggle.git
cd HDRToggle
make install      # 编译并运行安装脚本 · build and run the installer
make app          # 只编译，产物在 build/HDRToggle.app · build only
```

### App 图标 · App icon

图标同样由脚本画：

```bash
swift scripts/make-icon.swift hdr /tmp/icon.png   # 1024×1024 PNG
```

一张**日落画面**：深紫天空压到橙红、再压到金，太阳落在地平线上，下半被远山剪影吞掉一截，水面拖出一道倒影。中缝一根白线，线上一个白色圆拉手。

<p align="center">
  <img src="docs/icon-hdr.png" width="160" alt="HDR Toggle 图标 · App icon">
</p>

- **不做显示器**。屏幕里再写字，16px 下必然糊成一团；"一边灰一边艳"本身就是 HDR 的通用语言，不需要翻译。
- **左半去饱和到 0.28，不是 0**。0 是死灰，像没信号；0.6 以上左右几乎同色，32px 下只剩中间一个白点。0.28 是"还看得出是彩色照片、但明显比右边闷"的平衡点——这个数是在 32px 下实测定的，不是按大图好看定的。
- 左右两半的**明度完全相同**，唯一的差别是色度；所以小尺寸下的可辨性是硬约束。改这个数必须回到 32px 重新验。
- 拉手放在天空区，别压在太阳上（会变成一个光环，太阳就白画了）。
- 倒影用 `beginTransparencyLayer` + `destinationIn` 做双向羽化：竖向渐变给出衰减、横向渐变乘上去裁边。**叠横条会在重叠处加倍，必出梯田；用椭圆当形状会露出两侧弧线**，两条路都不通。
- 脚本里有确定性伪随机 `hsh(i, k)`：左右两半各画一遍，随机数必须一致，否则两边的波纹对不上。

`Resources/AppIcon.icns` 与 `CFBundleIconFile` 的接线方式同 SleepGuard。

> **编译时必须指定 `-target`。** 不给的话 `swiftc` 拿 SDK 当前版本当 `minos`，可能编出 `minos` 高于用户系统版本的二进制。dyld 照样能加载、程序照常运行，但 LaunchServices 会判定「与系统不兼容」，在 Dock / Finder 里显示带禁止标记的占位图标。`scripts/build-app.sh` 已固定为 `-target $(uname -m)-apple-macos12.0`。

## 命令行脚本 · CLI scripts

App 包内 `Contents/Resources/` 下附带两个命令行脚本（仓库里在 `scripts/`），终端可选使用：

*Two CLI helpers ship inside the app bundle at `Contents/Resources/` (and in `scripts/` in the repo):*

```bash
# HDR：status / on / off / toggle，目标可省略（all），也可用 main / 0 / 1
"/Applications/HDRToggle.app/Contents/Resources/hdr.py" status
"/Applications/HDRToggle.app/Contents/Resources/hdr.py" on
"/Applications/HDRToggle.app/Contents/Resources/hdr.py" toggle main

# 副屏 / 当前屏幕电源（DDC/CI）：toggle / on / off / status
"/Applications/HDRToggle.app/Contents/Resources/screen_power.py" toggle
"/Applications/HDRToggle.app/Contents/Resources/screen_power.py" status

# 不启动图标也能查/切目标屏（单屏时是当前屏幕）电源
"/Applications/HDRToggle.app/Contents/MacOS/HDRToggle" --ddc-status
"/Applications/HDRToggle.app/Contents/MacOS/HDRToggle" --ddc-toggle

# 输出诊断信息（系统显示器、每路 DDC 服务的 EDID 与 VCP 0xD6 响应），反馈兼容性问题时附上它
"/Applications/HDRToggle.app/Contents/MacOS/HDRToggle" --ddc-info
```

## 系统要求与前提 · Requirements

- macOS 12 及以上 · macOS 12 or later
- 支持 HDR 的显示器（HDR 开关才会生效）· HDR-capable displays for the HDR switch to have an effect
- 目标屏幕需在显示器 OSD 中打开 DDC/CI，且支持 VCP `0xD6` 电源指令；电源控制不限品牌，自动匹配副屏（单屏时匹配当前屏幕），双屏时可用 Option+左键手动切换目标
  *DDC/CI must be enabled in the target monitor's OSD and the monitor must support the VCP `0xD6` power control; no brand whitelist — the target is auto-matched (the secondary display, or the only display), and Option+click lets you switch targets on dual-display setups*
- 右键「显示器休眠」需要 `/etc/sudoers.d/hdrtoggle` 免密规则（方式 A 会自动配置）
  *Right-click display sleep needs the `/etc/sudoers.d/hdrtoggle` rule (set up automatically by Option A)*
- 官方 Release 是 universal binary（Apple Silicon + Intel）；自行编译同样支持两种架构
  *Official releases are universal binaries (Apple Silicon + Intel); building from source supports both architectures too*

## 卸载 · Uninstall

```bash
# 1. 停止并移除菜单栏图标 · Stop and remove the menu-bar items
launchctl bootout gui/$(id -u)/local.zhuyi.hdrtoggle

# 2. 删除应用、自启项、免密规则 · Remove app, login item and sudo rule
rm -rf /Applications/HDRToggle.app   # 装到用户目录时是 ~/Applications/HDRToggle.app
rm -f ~/Library/LaunchAgents/local.zhuyi.hdrtoggle.plist
sudo rm -f /etc/sudoers.d/hdrtoggle
```

## 已知限制 · Known limits

- HDR 底层调用 macOS 私有接口；未来系统更新若导致接口失效，表现为「点图标没反应」，届时可改用第三方工具（如 BetterDisplay）。
  *HDR relies on a private macOS interface; a future OS update may break it (clicking does nothing). Third-party tools like BetterDisplay are a fallback.*
- 目标屏幕被物理断电（拔电源线、按电源键彻底关闭）后，DDC 就唤不回来，需要手动按显示器电源键；OSD 里 DDC/CI 需保持开启。部分显示器或扩展坞不支持 DDC/CI 或 VCP `0xD6`，此时左键会显示 ✗，右键「显示器休眠」仍可用；遇到这种屏幕可运行 `--ddc-info` 把输出发到 Issue。
  *If the target monitor is physically powered off, DDC cannot wake it — press its power button. Keep DDC/CI enabled in its OSD. Some monitors or docks do not support DDC/CI or VCP `0xD6`; left-click then shows ✗, while right-click display sleep still works.*
- 「显示器休眠」是系统级行为，两块屏一起睡、动键鼠一起醒。
  *Display sleep is system-wide: both displays sleep together and wake on input.*
- 应用为 ad-hoc 签名、未做 Apple 公证，首次打开需按上面的方式放行。
  *The app is ad-hoc signed and not notarized; allow it on first launch as described above.*
- 没有后台轮询；HDR / 电源状态只在点击图标或显示器变化时更新。
  *No background polling; HDR and power state refresh only on click or display changes.*

## License · 许可证

[MIT](LICENSE)
