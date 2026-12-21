import Cocoa
import CoreGraphics
import IOKit

// MARK: - HDR（SkyLight 私有接口）

typealias SetHDRFn = @convention(c) (UInt32, Bool) -> Int32
typealias IsHDRFn  = @convention(c) (UInt32) -> Bool

final class HDRController {
    private var setFn: SetHDRFn?
    private var isFn: IsHDRFn?

    init() {
        if let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) {
            if let s = dlsym(h, "CoreDisplay_Display_SetHDRModeEnabled") {
                setFn = unsafeBitCast(s, to: SetHDRFn.self)
            }
            if let i = dlsym(h, "CoreDisplay_Display_IsHDRModeEnabled") {
                isFn = unsafeBitCast(i, to: IsHDRFn.self)
            }
        }
    }

    func displays() -> [UInt32] {
        var count: UInt32 = 0
        var ids = [UInt32](repeating: 0, count: 16)
        ids.withUnsafeMutableBufferPointer { buf in
            _ = CGGetActiveDisplayList(UInt32(buf.count), buf.baseAddress, &count)
        }
        return Array(ids.prefix(Int(count)))
    }

    /// 按屏幕左上角 x 坐标从左到右排序：第一个＝左屏，第二个＝右屏
    func ordered() -> [UInt32] {
        displays().sorted { a, b in
            CGDisplayBounds(a).origin.x < CGDisplayBounds(b).origin.x
        }
    }

    func isOn(_ id: UInt32) -> Bool { isFn?(id) ?? false }

    func toggle(_ id: UInt32) { _ = setFn?(id, !isOn(id)) }
}

// MARK: - 副屏 DDC/CI 电源（IOAVService，纯 Swift，不依赖 python）

enum PowerState {
    case on
    case off
}

final class MonitorDDC {
    typealias CreateFn = @convention(c) (CFAllocator?, UInt32) -> UnsafeMutableRawPointer?
    typealias I2CFn    = @convention(c) (UnsafeMutableRawPointer?, UInt32, UInt32,
                                         UnsafeMutablePointer<UInt8>?, UInt32) -> UInt32

    private var createFn: CreateFn?
    private var readFn: I2CFn?
    private var writeFn: I2CFn?

    private static let philipsVendor: UInt16 = 0x410C
    private static let vcpPower: UInt8 = 0xD6
    private static let powerOn: UInt16 = 0x01
    private static let powerOff: UInt16 = 0x04

    init() {
        if let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) {
            if let p = dlsym(h, "IOAVServiceCreateWithService") { createFn = unsafeBitCast(p, to: CreateFn.self) }
            if let p = dlsym(h, "IOAVServiceReadI2C")           { readFn   = unsafeBitCast(p, to: I2CFn.self) }
            if let p = dlsym(h, "IOAVServiceWriteI2C")          { writeFn  = unsafeBitCast(p, to: I2CFn.self) }
        }
    }

    /// 找到飞利浦那台的 IOAVService（用 EDID 里的 vendor 识别，不靠端口顺序）
    private func philipsService() -> UnsafeMutableRawPointer? {
        guard let create = createFn, readFn != nil else { return nil }
        guard let matching = IOServiceMatching("DCPAVServiceProxy") else { return nil }
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iter) }

        var svc = IOIteratorNext(iter)
        while svc != 0 {
            if let av = create(nil, svc), vendor(of: av) == Self.philipsVendor {
                IOObjectRelease(svc)
                return av
            }
            IOObjectRelease(svc)
            svc = IOIteratorNext(iter)
        }
        return nil
    }

    private func vendor(of av: UnsafeMutableRawPointer) -> UInt16 {
        var buf = [UInt8](repeating: 0, count: 128)
        _ = readFn?(av, 0x50, 0, &buf, 128)
        return UInt16(buf[8]) << 8 | UInt16(buf[9])
    }

    private func getVCP(_ av: UnsafeMutableRawPointer, _ feature: UInt8,
                        tries: Int = 4, delay: UInt32 = 100_000) -> UInt16? {
        var resp = [UInt8](repeating: 0, count: 12)
        for _ in 0..<tries {
            var req: [UInt8] = [0x82, 0x01, feature, 0]
            req[3] = 0x82 ^ 0x01 ^ feature
            _ = writeFn?(av, 0x37, 0x51, &req, 4)
            usleep(delay)
            _ = readFn?(av, 0x37, 0x51, &resp, 12)
            if resp[0] == 0x6E {
                return UInt16(resp[8]) << 8 | UInt16(resp[9])
            }
            usleep(delay)
        }
        return nil
    }

    private func setVCP(_ av: UnsafeMutableRawPointer, _ feature: UInt8, _ value: UInt16) -> Bool {
        var data: [UInt8] = [0x84, 0x03, feature,
                             UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF), 0]
        data[5] = 0x84 ^ 0x03 ^ feature ^ data[3] ^ data[4]
        return writeFn?(av, 0x37, 0x51, &data, 6) == 0
    }

    /// 当前电源状态（1 = 开，其余视为待机）
    func currentState() -> PowerState? {
        guard let av = philipsService(), let v = getVCP(av, Self.vcpPower) else { return nil }
        return v == 1 ? .on : .off
    }

    /// 开/关切换；成功返回切换后的状态，失败返回 nil
    func toggle() -> PowerState? {
        guard let av = philipsService() else { return nil }
        let cur = getVCP(av, Self.vcpPower)
        let turnOff = (cur == 1)
        guard setVCP(av, Self.vcpPower, turnOff ? Self.powerOff : Self.powerOn) else { return nil }
        usleep(300_000)
        if let v = getVCP(av, Self.vcpPower) {
            return v == 1 ? .on : .off
        }
        return turnOff ? .off : .on
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    let ctrl = HDRController()
    let ddc = MonitorDDC()

    var hdrItem: NSStatusItem!
    var powerItem: NSStatusItem!

    var powerState: PowerState = .off
    var stateKnown = false

    var feedbackText: String?
    var feedbackGen = 0
    var lastSig = ""

    // 右键「两块屏休眠」的倒计时状态（可再点一次取消）
    var sleepPending = false
    var sleepGen = 0
    let sleepCountdown = 2             // 倒计时起点秒数（2 = 显示「休眠 2」「休眠 1」各一秒）

    let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)

    func applicationDidFinishLaunching(_ notification: Notification) {
        log("didFinishLaunching bundle=\(Bundle.main.bundlePath)")

        // 图标一：HDR（左键切左屏，右键切右屏）
        hdrItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = hdrItem.button {
            b.target = self
            b.action = #selector(onHDRClick)
            b.imagePosition = .noImage
            b.font = font
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        // 图标二：屏幕电源（左键关/开副屏，右键显示器休眠）
        powerItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = powerItem.button {
            b.target = self
            b.action = #selector(onPowerClick)
            b.imagePosition = .noImage
            b.font = font
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        refresh()
        applyPowerTitle()

        // 启动时读一次副屏电源状态（之后不再轮询）
        readPowerState()

        // 显示器插拔/分辨率变化：刷新 HDR 和电源状态
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.refresh(force: true)
            self?.readPowerState()
        }
    }

    func log(_ s: String) {
        FileHandle.standardError.write(("[" + ISO8601DateFormatter().string(from: Date()) + "] " + s + "\n").data(using: .utf8)!)
    }

    func isRightClick() -> Bool {
        let ev = NSApp.currentEvent
        return (ev?.type == .rightMouseUp) || (ev?.modifierFlags.contains(.control) ?? false)
    }

    // 左键切左屏 HDR，右键切右屏 HDR
    @objc func onHDRClick() {
        let d = ctrl.ordered()
        if d.count >= 2 {
            ctrl.toggle(isRightClick() ? d[1] : d[0])
        } else if let only = d.first {
            ctrl.toggle(only)
        }
        refresh()
    }

    // 左键：副屏电源开关；右键：显示器休眠
    @objc func onPowerClick() {
        if isRightClick() {
            log("right-click detected on power item")
            startSleepCountdown()
        } else {
            log("left-click detected on power item")
            powerToggle()
        }
    }

    func powerToggle() {
        showFeedback("副屏 ⋯", seconds: 1.5)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let newState = self.ddc.toggle()
            DispatchQueue.main.async {
                if let s = newState {
                    self.setState(s)
                } else {
                    self.showFeedback("副屏 ✗", seconds: 2.0)
                }
            }
        }
    }

    /// 右键：先倒计时（图标上可见），到点再真的休眠；倒计时期间再点一次＝取消
    func startSleepCountdown() {
        if sleepPending {
            sleepGen += 1
            sleepPending = false
            log("sleep cancelled by second click")
            showFeedback("已取消", seconds: 1.6)
            return
        }
        sleepPending = true
        sleepGen += 1
        let gen = sleepGen
        log("sleep countdown started")
        tickSleep(gen, remaining: sleepCountdown)
    }

    private func tickSleep(_ gen: Int, remaining: Int) {
        guard sleepPending, gen == sleepGen else { return }
        if remaining <= 0 {
            displaySleep()
            return
        }
        showFeedback("休眠 \(remaining)", seconds: 1.5)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self = self, self.sleepPending, self.sleepGen == gen else { return }
            self.tickSleep(gen, remaining: remaining - 1)
        }
    }

    func displaySleep() {
        log("display sleep executing")
        sleepPending = false
        // 保持一个「正在执行」的可见状态，让人看到最后一次确认
        showFeedback("休眠中", seconds: 3.0)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-n", "/usr/bin/pmset", "displaysleepnow"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] proc in
            if proc.terminationStatus != 0 {
                DispatchQueue.main.async {
                    self?.showFeedback("休眠 ✗", seconds: 2.0)
                }
            }
        }
        // 稍等一下再真的睡，让菜单栏先把「休眠中」画出来
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            do {
                try p.run()
                self.log("display sleep launched")
            } catch {
                self.log("display sleep failed: \(error)")
                self.showFeedback("休眠 ✗", seconds: 2.0)
            }
        }
    }

    func readPowerState() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            if let s = self.ddc.currentState() {
                DispatchQueue.main.async { self.setState(s) }
            }
        }
    }

    func setState(_ s: PowerState) {
        feedbackGen += 1
        feedbackText = nil
        powerState = s
        stateKnown = true
        applyPowerTitle()
    }

    /// 短暂显示反馈文字（失败、处理中等），到时恢复为状态文字
    func showFeedback(_ text: String, seconds: Double) {
        feedbackGen += 1
        let gen = feedbackGen
        feedbackText = text
        applyPowerTitle()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self = self, self.feedbackGen == gen else { return }
            self.feedbackText = nil
            self.applyPowerTitle()
        }
    }

    func applyPowerTitle() {
        guard let b = powerItem.button else { return }
        if let t = feedbackText {
            // 反馈文字用醒目颜色：出错红色，其余橙色，确保「按到了」看得见
            let color: NSColor = t.contains("✗") ? .systemRed : .systemOrange
            b.attributedTitle = NSAttributedString(string: t, attributes: [
                .font: font,
                .foregroundColor: color
            ])
            return
        }
        if stateKnown {
            b.title = (powerState == .on) ? "副屏 ●" : "副屏 ○"
        } else {
            b.title = "副屏"
        }
        b.toolTip = "●＝开 ○＝待机\n左键：副屏开/关｜右键：两块屏休眠（2 秒倒计时，再点一次取消）"
    }

    func refresh(force: Bool = false) {
        let d = ctrl.ordered()
        var sig = "n=\(d.count)"
        var l = false
        var r = false
        if d.count >= 2 {
            l = ctrl.isOn(d[0])
            r = ctrl.isOn(d[1])
        } else if let only = d.first {
            l = ctrl.isOn(only)
        }
        sig += "|\(l)|\(r)"
        if !force && sig == lastSig { return }
        lastSig = sig

        let ms = NSMutableAttributedString()
        ms.append(NSAttributedString(string: "HDR ", attributes: [
            .font: font,
            .foregroundColor: NSColor.labelColor
        ]))
        func glyph(_ on: Bool) -> NSAttributedString {
            return NSAttributedString(string: on ? "●" : "○", attributes: [
                .font: font,
                .foregroundColor: on ? NSColor.systemGreen : NSColor.secondaryLabelColor
            ])
        }
        if d.count >= 2 {
            ms.append(glyph(l))
            ms.append(NSAttributedString(string: " ", attributes: [.font: font]))
            ms.append(glyph(r))
            hdrItem.button?.toolTip = "●＝开 ○＝关\n左：左屏（小米） \(l ? "开" : "关")\n右：右屏（飞利浦） \(r ? "开" : "关")\n左键切左屏 HDR｜右键切右屏 HDR"
        } else if d.first != nil {
            ms.append(glyph(l))
            hdrItem.button?.toolTip = "只检测到 1 块屏幕"
        } else {
            ms.append(NSAttributedString(string: "--", attributes: [.font: font]))
        }
        hdrItem.button?.attributedTitle = ms
    }
}

// MARK: - 隐藏命令行开关（方便终端验证，不影响正常使用）

if CommandLine.arguments.contains("--ddc-status") {
    let s = MonitorDDC().currentState()
    switch s {
    case .on?:   print("on")
    case .off?:  print("off")
    case nil:    print("unknown")
    }
    exit(0)
}

if CommandLine.arguments.contains("--ddc-toggle") {
    let s = MonitorDDC().toggle()
    switch s {
    case .on?:   print("on")
    case .off?:  print("off")
    case nil:    print("failed")
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
