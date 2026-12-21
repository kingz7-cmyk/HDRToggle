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

// MARK: - 显示器电源（DDC/CI，任意品牌，IOAVService，纯 Swift，不依赖 python）

enum PowerState {
    case on
    case off
}

struct DisplayIdentity: Equatable {
    let vendor: UInt16
    let product: UInt16
    let serial: UInt32

    var key: String { "\(vendor)-\(product)-\(serial)" }
}

struct DDCCandidate {
    let av: UnsafeMutableRawPointer
    let identity: DisplayIdentity
}

final class MonitorDDC {
    typealias CreateFn = @convention(c) (CFAllocator?, UInt32) -> UnsafeMutableRawPointer?
    typealias I2CFn    = @convention(c) (UnsafeMutableRawPointer?, UInt32, UInt32,
                                         UnsafeMutablePointer<UInt8>?, UInt32) -> UInt32

    private var createFn: CreateFn?
    private var readFn: I2CFn?
    private var writeFn: I2CFn?

    private static let vcpPower: UInt8 = 0xD6
    private static let powerOn: UInt16 = 0x01
    private static let powerOff: UInt16 = 0x04
    private static let standby: UInt16 = 0x02
    private static let suspend: UInt16 = 0x03
    private static let overrideKey = "ddcTargetOverride"

    /// 最近一次操作失败的原因（写日志用）
    private(set) var lastFailure = ""
    /// 最近一次选中的目标屏 EDID 身份
    private(set) var lastTargetIdentity: DisplayIdentity?

    init() {
        if let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) {
            if let p = dlsym(h, "IOAVServiceCreateWithService") { createFn = unsafeBitCast(p, to: CreateFn.self) }
            if let p = dlsym(h, "IOAVServiceReadI2C")           { readFn   = unsafeBitCast(p, to: I2CFn.self) }
            if let p = dlsym(h, "IOAVServiceWriteI2C")          { writeFn  = unsafeBitCast(p, to: I2CFn.self) }
        }
    }

    /// 读取某路 DDC 服务对应显示器的 EDID 身份（厂商 / 型号 / 序列号）
    private func identity(of av: UnsafeMutableRawPointer) -> DisplayIdentity {
        var buf = [UInt8](repeating: 0, count: 128)
        _ = readFn?(av, 0x50, 0, &buf, 128)
        let vendor = UInt16(buf[8]) << 8 | UInt16(buf[9])
        let product = UInt16(buf[11]) << 8 | UInt16(buf[10])
        let serial = UInt32(buf[12]) | UInt32(buf[13]) << 8 | UInt32(buf[14]) << 16 | UInt32(buf[15]) << 24
        return DisplayIdentity(vendor: vendor, product: product, serial: serial)
    }

    /// 所有活动显示器，按左上角 x 坐标从左到右排序
    static func activeDisplayIDs() -> [UInt32] {
        var count: UInt32 = 0
        var ids = [UInt32](repeating: 0, count: 16)
        ids.withUnsafeMutableBufferPointer { buf in
            _ = CGGetActiveDisplayList(UInt32(buf.count), buf.baseAddress, &count)
        }
        return Array(ids.prefix(Int(count))).sorted { a, b in
            CGDisplayBounds(a).origin.x < CGDisplayBounds(b).origin.x
        }
    }

    /// 自动目标：优先副屏（非主屏、从左到右第一块），只有一块屏时就是它自己
    static func targetDisplayID() -> UInt32? {
        let active = activeDisplayIDs()
        let main = CGMainDisplayID()
        return active.first(where: { $0 != main }) ?? active.first
    }

    static func systemIdentity(of id: UInt32) -> DisplayIdentity {
        DisplayIdentity(vendor: UInt16(truncatingIfNeeded: CGDisplayVendorNumber(id)),
                        product: UInt16(truncatingIfNeeded: CGDisplayModelNumber(id)),
                        serial: CGDisplaySerialNumber(id))
    }

    /// 枚举所有 DCPAVServiceProxy 并读取各自的 EDID 身份
    private func enumerateServices() -> [DDCCandidate] {
        guard let create = createFn, readFn != nil, writeFn != nil else { return [] }
        guard let matching = IOServiceMatching("DCPAVServiceProxy") else { return [] }
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iter) }

        var out: [DDCCandidate] = []
        var svc = IOIteratorNext(iter)
        while svc != 0 {
            defer {
                IOObjectRelease(svc)
                svc = IOIteratorNext(iter)
            }
            guard let av = create(nil, svc) else { continue }
            out.append(DDCCandidate(av: av, identity: identity(of: av)))
        }
        return out
    }

    /// 真正问一句 DDC：能回应才算支持（VCP 0xD6 或 0x10 任一有响应）
    private func probe(_ av: UnsafeMutableRawPointer) -> Bool {
        if getVCP(av, Self.vcpPower, tries: 2, delay: 80_000) != nil { return true }
        return getVCP(av, 0x10, tries: 2, delay: 80_000) != nil
    }

    /// 释放 enumerateServices / ddcCandidates 创建出来的 IOAVService 对象
    static func release(_ candidates: [DDCCandidate]) {
        for c in candidates {
            Unmanaged<CFTypeRef>.fromOpaque(c.av).release()
        }
    }

    /// 能响应 DDC 的服务（不看品牌）：优先只收能读 VCP 0xD6 的屏；
    /// 一台都读不到时再退而求其次，用亮度 0x10 探测可通信的屏。
    /// 返回的候选由调用方负责用 release(_:) 释放。
    func ddcCandidates() -> [DDCCandidate] {
        let all = enumerateServices()
        let powerAware = all.filter { getVCP($0.av, Self.vcpPower, tries: 2, delay: 80_000) != nil }
        let keep = powerAware.isEmpty ? all.filter { probe($0.av) } : powerAware
        let keepAddrs = Set(keep.map { UInt(bitPattern: $0.av) })
        for c in all where !keepAddrs.contains(UInt(bitPattern: c.av)) {
            Unmanaged<CFTypeRef>.fromOpaque(c.av).release()
        }
        return keep
    }

    /// 选定目标屏：手动指定 > EDID 精确匹配自动目标 > 探测兜底
    private func resolveCandidate(_ candidates: [DDCCandidate]) -> DDCCandidate? {
        guard !candidates.isEmpty else { return nil }

        // 1. 用户手动选的（Option+点击），显示器还接着就优先
        if let saved = UserDefaults.standard.string(forKey: Self.overrideKey),
           let hit = candidates.first(where: { $0.identity.key == saved }) {
            lastTargetIdentity = hit.identity
            return hit
        }

        // 2. 按 EDID 身份匹配自动目标（双屏副屏 / 单屏当前屏）
        if let targetID = Self.targetDisplayID() {
            let target = Self.systemIdentity(of: targetID)
            if target.vendor != 0 {
                if let exact = candidates.first(where: {
                    $0.identity.vendor == target.vendor && $0.identity.product == target.product &&
                    target.serial != 0 && $0.identity.serial == target.serial
                }) {
                    lastTargetIdentity = exact.identity
                    return exact
                }
                if let same = candidates.first(where: {
                    $0.identity.vendor == target.vendor && $0.identity.product == target.product
                }) {
                    lastTargetIdentity = same.identity
                    return same
                }
            }
        }

        // 3. 兜底：只有一个候选就用它；否则排除主屏后选第一个能响应的
        if candidates.count == 1 {
            lastTargetIdentity = candidates[0].identity
            return candidates[0]
        }
        let main = Self.systemIdentity(of: CGMainDisplayID())
        if let nonMain = candidates.first(where: {
            !($0.identity.vendor == main.vendor && $0.identity.product == main.product &&
              (main.serial == 0 || $0.identity.serial == main.serial))
        }) {
            lastTargetIdentity = nonMain.identity
            return nonMain
        }
        lastTargetIdentity = candidates[0].identity
        return candidates[0]
    }

    /// Option+点击：在所有能响应 DDC 的屏幕之间轮换，并记住这次选择
    func cycleTarget() -> DisplayIdentity? {
        let candidates = ddcCandidates()
        defer { Self.release(candidates) }
        guard !candidates.isEmpty else {
            lastFailure = "no-ddc-target"
            lastTargetIdentity = nil
            return nil
        }
        let cur = resolveCandidate(candidates)
        let idx = cur.flatMap { c in candidates.firstIndex(where: { $0.identity == c.identity }) } ?? -1
        let next = candidates[(idx + 1) % candidates.count]
        UserDefaults.standard.set(next.identity.key, forKey: Self.overrideKey)
        lastTargetIdentity = next.identity
        return next.identity
    }

    /// DDC/CI 回复帧校验：目的地址 0x6E、功能码一致、全部字节异或为 0x50
    private func validReply(_ resp: [UInt8], feature: UInt8) -> Bool {
        guard resp[0] == 0x6E, resp[4] == feature else { return false }
        var x: UInt8 = 0
        for i in 0..<11 { x ^= resp[i] }
        return x == 0x50
    }

    private func getVCP(_ av: UnsafeMutableRawPointer, _ feature: UInt8,
                        tries: Int = 4, delay: UInt32 = 120_000) -> UInt16? {
        var loose: UInt16?   // 回复头与功能码对得上、但校验和不合规（个别显示器固件如此）
        for _ in 0..<tries {
            var req: [UInt8] = [0x82, 0x01, feature, 0]
            req[3] = 0x82 ^ 0x01 ^ feature
            _ = writeFn?(av, 0x37, 0x51, &req, 4)
            usleep(delay)
            var resp = [UInt8](repeating: 0, count: 12)
            _ = readFn?(av, 0x37, 0x51, &resp, 12)
            if resp[0] == 0x6E && resp[4] == feature {
                let value = UInt16(resp[8]) << 8 | UInt16(resp[9])
                if validReply(resp, feature: feature) { return value }
                if loose == nil { loose = value }
            }
            usleep(delay)
        }
        return loose
    }

    private func setVCP(_ av: UnsafeMutableRawPointer, _ feature: UInt8, _ value: UInt16) -> Bool {
        var data: [UInt8] = [0x84, 0x03, feature,
                             UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF), 0]
        data[5] = 0x84 ^ 0x03 ^ feature ^ data[3] ^ data[4]
        return writeFn?(av, 0x37, 0x51, &data, 6) == 0
    }

    // 有些显示器只能写不能读：按 EDID 身份在本地记住上次成功切换后的状态
    private func stateKey(_ identity: DisplayIdentity) -> String { "ddcState.\(identity.key)" }

    private func storedState(_ identity: DisplayIdentity) -> PowerState? {
        switch UserDefaults.standard.string(forKey: stateKey(identity)) {
        case "on":  return .on
        case "off": return .off
        default:    return nil
        }
    }

    private func storeState(_ state: PowerState, _ identity: DisplayIdentity) {
        UserDefaults.standard.set(state == .on ? "on" : "off", forKey: stateKey(identity))
    }

    /// 当前电源状态（1 = 开，其余视为待机）；读不到时回退到本地记住的状态
    func currentState() -> PowerState? {
        let candidates = ddcCandidates()
        defer { Self.release(candidates) }
        guard let c = resolveCandidate(candidates) else {
            lastTargetIdentity = nil
            return nil
        }
        if let v = getVCP(c.av, Self.vcpPower) { return v == 1 ? .on : .off }
        return storedState(c.identity)
    }

    /// 开/关切换；成功返回切换后的状态，失败返回 nil
    func toggle() -> PowerState? {
        lastFailure = ""
        let candidates = ddcCandidates()
        defer { Self.release(candidates) }
        guard let c = resolveCandidate(candidates) else {
            lastFailure = "no-ddc-target"
            lastTargetIdentity = nil
            return nil
        }
        let av = c.av
        let readback = getVCP(av, Self.vcpPower)
        let known: PowerState? = readback.map { $0 == 1 ? .on : .off } ?? storedState(c.identity)
        let turnOff = (known ?? .on) == .on

        if turnOff {
            // 先发标准 DPMS Off 0x04；部分型号只认 Standby / Suspend，读回仍是开时依次回退
            for value in [Self.powerOff, Self.standby, Self.suspend] {
                guard setVCP(av, Self.vcpPower, value) else { continue }
                usleep(450_000)
                if let v = getVCP(av, Self.vcpPower) {
                    if v != 1 {
                        storeState(.off, c.identity)
                        return .off
                    }
                } else {
                    // 写入成功但显示器已不再响应读取：按已关闭处理
                    storeState(.off, c.identity)
                    return .off
                }
            }
            lastFailure = "power-off-no-effect"
            return nil
        } else {
            // 唤醒：显示器从待机恢复监听需要时间，0x01 最多重试 3 次
            for attempt in 0..<3 {
                guard setVCP(av, Self.vcpPower, Self.powerOn) else {
                    usleep(300_000)
                    continue
                }
                usleep(attempt == 2 ? 350_000 : 550_000)
                if let v = getVCP(av, Self.vcpPower) {
                    if v == 1 {
                        storeState(.on, c.identity)
                        return .on
                    }
                } else if attempt == 0 {
                    // 写入成功但无法读回：按已打开处理
                    storeState(.on, c.identity)
                    return .on
                }
            }
            lastFailure = "wake-no-effect"
            return nil
        }
    }

    /// 终端诊断：列出系统显示器、每路 DDC 服务的 EDID 与响应情况（--ddc-info）
    static func diagnosticReport() -> String {
        var out = "HDR Toggle · DDC 诊断 / Diagnostics\n\n"
        let ddc = MonitorDDC()

        out += "系统显示器 · System displays:\n"
        let main = CGMainDisplayID()
        for id in activeDisplayIDs() {
            let s = systemIdentity(of: id)
            out += String(format: "  - id=%u%@ vendor=0x%04X product=0x%04X serial=%u\n",
                          id, id == main ? " (main)" : "",
                          UInt32(s.vendor), UInt32(s.product), s.serial)
        }

        out += "\nDDC 服务 · DDC services:\n"
        let services = ddc.enumerateServices()
        defer { Self.release(services) }
        if services.isEmpty { out += "  (none)\n" }
        for c in services {
            let responsive = ddc.probe(c.av)
            let vcp = ddc.getVCP(c.av, vcpPower, tries: 2, delay: 80_000)
            let vcpText = vcp.map { String(format: "0x%04X", UInt32($0)) } ?? "n/a"
            out += String(format: "  - vendor=0x%04X product=0x%04X serial=%u responsive=%@ VCP_D6=%@\n",
                          UInt32(c.identity.vendor), UInt32(c.identity.product), c.identity.serial,
                          responsive ? "yes" : "no", vcpText)
        }

        out += "\n"
        let candidates = ddc.ddcCandidates()
        defer { Self.release(candidates) }
        if let t = ddc.resolveCandidate(candidates)?.identity {
            out += String(format: "目标屏 · Target: vendor=0x%04X product=0x%04X serial=%u\n",
                          UInt32(t.vendor), UInt32(t.product), t.serial)
        } else {
            out += "目标屏 · Target: 未找到可响应的 DDC 屏幕 · no responsive DDC display\n"
        }
        return out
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
    var targetLabel = ""

    // 所有 DDC 读写都走同一条串行队列；用户操作再加互斥，避免连点造成指令交错
    let ddcQueue = DispatchQueue(label: "local.zhuyi.hdrtoggle.ddc", qos: .userInitiated)
    var ddcBusy = false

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

        // 图标二：屏幕电源（左键关/开目标屏，Option+左键切换目标屏，右键显示器休眠）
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

        // 启动时读一次电源状态（之后不再轮询）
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

    var isDualDisplay: Bool { ctrl.ordered().count >= 2 }

    func displayName(_ id: UInt32) -> String {
        for screen in NSScreen.screens {
            if let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
               n.uint32Value == id, !screen.localizedName.isEmpty {
                return screen.localizedName
            }
        }
        return "显示器"
    }

    func displayName(for identity: DisplayIdentity) -> String {
        let ids = ctrl.displays()
        for id in ids {
            let s = MonitorDDC.systemIdentity(of: id)
            if s.vendor == identity.vendor && s.product == identity.product &&
               (identity.serial == 0 || s.serial == 0 || s.serial == identity.serial) {
                return displayName(id)
            }
        }
        for id in ids {
            let s = MonitorDDC.systemIdentity(of: id)
            if s.vendor == identity.vendor && s.product == identity.product {
                return displayName(id)
            }
        }
        return "显示器"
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

    // 左键：目标屏电源开关；Option+左键：切换目标屏；右键：显示器休眠
    @objc func onPowerClick() {
        if isRightClick() {
            log("right-click detected on power item")
            startSleepCountdown()
            return
        }
        let ev = NSApp.currentEvent
        if ev?.modifierFlags.contains(.option) ?? false {
            if ddcBusy {
                log("option-click ignored: DDC busy")
                showFeedback("请稍候", seconds: 1.0)
                return
            }
            ddcBusy = true
            log("option-click: cycle DDC target")
            ddcQueue.async { [weak self] in
                guard let self = self else { return }
                let id = self.ddc.cycleTarget()
                DispatchQueue.main.async {
                    self.ddcBusy = false
                    if let id = id {
                        let name = self.displayName(for: id)
                        self.targetLabel = name
                        self.stateKnown = false
                        self.log("DDC target switched to \(name) [\(id.key)]")
                        self.readPowerState()
                        self.showFeedback("已切换", seconds: 1.4)
                    } else {
                        self.targetLabel = ""
                        self.stateKnown = false
                        self.applyPowerTitle()
                        self.log("no DDC target to switch to")
                        self.showFeedback("无可选", seconds: 1.6)
                    }
                }
            }
            return
        }
        log("left-click detected on power item")
        powerToggle()
    }

    func powerToggle() {
        if ddcBusy {
            log("left-click ignored: DDC busy")
            return
        }
        ddcBusy = true
        let dual = isDualDisplay
        showFeedback(dual ? "副屏 ⋯" : "⋯", seconds: 8.0)
        ddcQueue.async { [weak self] in
            guard let self = self else { return }
            let newState = self.ddc.toggle()
            let failure = self.ddc.lastFailure
            let target = self.ddc.lastTargetIdentity
            DispatchQueue.main.async {
                self.ddcBusy = false
                if let id = target {
                    self.targetLabel = self.displayName(for: id)
                } else {
                    self.targetLabel = ""
                }
                if let s = newState {
                    self.setState(s)
                } else {
                    if target == nil { self.stateKnown = false }
                    self.log("power toggle failed: \(failure)")
                    self.showFeedback(self.isDualDisplay ? "副屏 ✗" : "✗", seconds: 2.0)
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
        ddcQueue.async { [weak self] in
            guard let self = self else { return }
            let s = self.ddc.currentState()
            let id = self.ddc.lastTargetIdentity
            DispatchQueue.main.async {
                if let id = id {
                    self.targetLabel = self.displayName(for: id)
                } else {
                    self.targetLabel = ""
                }
                if let s = s {
                    self.setState(s)
                } else {
                    // 目标被拔掉 / 读不到状态：清掉旧状态，避免悬停提示显示过期信息
                    self.stateKnown = false
                    self.applyPowerTitle()
                }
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

    /// 短暂显示反馈文字（失败、处理中等），到时恢复为状态文字 / 图标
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
        let dual = isDualDisplay

        if let t = feedbackText {
            // 反馈文字用醒目颜色：出错红色，其余橙色，确保「按到了」看得见
            let color: NSColor = t.contains("✗") ? .systemRed : .systemOrange
            b.image = nil
            b.imagePosition = .noImage
            b.attributedTitle = NSAttributedString(string: t, attributes: [
                .font: font,
                .foregroundColor: color
            ])
            return
        }

        if dual {
            b.image = nil
            b.imagePosition = .noImage
            if stateKnown {
                b.title = (powerState == .on) ? "副屏 ●" : "副屏 ○"
            } else {
                b.title = "副屏"
            }
        } else {
            // 单屏：不显示文字，只给一个显示器图标，状态放在悬停提示里
            if let img = NSImage(systemSymbolName: "display", accessibilityDescription: "屏幕开关") {
                img.isTemplate = true
                b.title = ""
                b.image = img
                b.imagePosition = .imageOnly
            } else {
                // 极少数系统取不到 SF Symbol 时退回一个符号字符，避免状态栏空白
                b.image = nil
                b.imagePosition = .noImage
                b.title = "▭"
                b.font = font
            }
        }

        let target = targetLabel.isEmpty ? "" : "当前控制：\(targetLabel)\n"
        if dual {
            b.toolTip = "\(target)●＝开 ○＝待机\n左键：副屏开/关｜Option+左键：切换控制哪块屏｜右键：两块屏休眠（2 秒倒计时，再点一次取消）"
        } else {
            let stateText = stateKnown ? (powerState == .on ? "开" : "待机") : "未知"
            b.toolTip = "屏幕开关 · \(stateText)\n\(target)左键：关闭/点亮这块屏幕（DDC/CI）｜右键：显示器休眠（2 秒倒计时，再点一次取消）"
        }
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
            let left = displayName(d[0]), right = displayName(d[1])
            hdrItem.button?.toolTip = "●＝开 ○＝关\n左：左屏（\(left)） \(l ? "开" : "关")\n右：右屏（\(right)） \(r ? "开" : "关")\n左键切左屏 HDR｜右键切右屏 HDR"
        } else if let only = d.first {
            ms.append(glyph(l))
            hdrItem.button?.toolTip = "只检测到 1 块屏幕（\(displayName(only))）\nHDR \(l ? "开" : "关")\n左键或右键切换 HDR"
        } else {
            ms.append(NSAttributedString(string: "--", attributes: [.font: font]))
            hdrItem.button?.toolTip = "未检测到屏幕"
        }
        hdrItem.button?.attributedTitle = ms
        // 单屏 / 双屏切换时图标样式会变，顺便刷新电源图标
        applyPowerTitle()
    }
}

// MARK: - 隐藏命令行开关（方便终端验证，不影响正常使用）

if CommandLine.arguments.contains("--ddc-info") {
    print(MonitorDDC.diagnosticReport())
    exit(0)
}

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
