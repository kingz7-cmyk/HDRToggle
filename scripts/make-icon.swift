#!/usr/bin/env swift
//
// 生成 App 图标用的 1024×1024 PNG（圆角外透明）
//   usage: swift scripts/make-icon.swift <sleep|hdr> <out.png>
//
// 两个 App 互为对仗：
//   sleep → 暗月面（噪声叠出的月壤）+ 凹刻月牙（无环）
//   hdr   → 暖白底 + 显示器轮廓 + 屏幕里写满 HDR（无环）
//
import AppKit

let args = CommandLine.arguments
guard args.count >= 3, ["sleep", "hdr"].contains(args[1]) else {
    FileHandle.standardError.write("usage: make-icon <sleep|hdr> <out.png>\n".data(using: .utf8)!)
    exit(1)
}
let kind = args[1]
let outURL = URL(fileURLWithPath: args[2])

func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

let ink = c(26, 26, 30)        // #1A1A1E 主墨
let isDark = (kind == "sleep")

let S: CGFloat = 1024
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S),
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
      let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
    FileHandle.standardError.write("bitmap context failed\n".data(using: .utf8)!)
    exit(2)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = ctx
ctx.cgContext.setShouldAntialias(true)

let cx: CGFloat = 512, cy: CGFloat = 512

// 底座：macOS 图标网格（824 主体 + 100 留白）
let bodyRect = NSRect(x: 100, y: 100, width: 824, height: 824)
let body = NSBezierPath(roundedRect: bodyRect, xRadius: 185, yRadius: 185)

// 外投影
ctx.cgContext.saveGState()
ctx.cgContext.setShadow(offset: CGSize(width: 0, height: -12), blur: 26,
                        color: NSColor(white: 0, alpha: isDark ? 0.22 : 0.10).cgColor)
NSColor.white.setFill()
body.fill()
ctx.cgContext.restoreGState()

// 纵向渐变（angle -90 起始色在上）
// sleep 的表面要亮得能衬托凹槽：月牙里是纯黑，外面是灰。
let topColor = isDark ? c(64, 64, 67) : c(253, 253, 252)
let bottomColor = isDark ? c(34, 34, 37) : c(240, 239, 234)
NSGradient(colors: [topColor, bottomColor])?.draw(in: body, angle: -90)

// 内描边
(isDark ? NSColor(white: 1, alpha: 0.10) : NSColor(white: 0, alpha: 0.06)).setStroke()
let border = NSBezierPath(roundedRect: bodyRect.insetBy(dx: 1.5, dy: 1.5),
                          xRadius: 183, yRadius: 183)
border.lineWidth = 3
border.stroke()

if kind == "sleep" {
    // ── 夜景：一段有砖石质感的城墙，月亮挂在上面，墙头插一杆旗 ──
    // 三层：夜空（带星）／城墙（错缝砖 + 压顶石 + 侧光）／月亮与旗（唯一亮部）
    var seed: UInt64 = 20261226
    func rnd() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((seed >> 33) & 0x7FFF_FFFF) / CGFloat(0x7FFF_FFFF)
    }

    NSGraphicsContext.saveGraphicsState()
    body.addClip()

    // 夜空：上深下略亮（地平线那边借一点微光）
    NSGradient(colors: [NSColor(srgbRed: 14 / 255, green: 16 / 255, blue: 23 / 255, alpha: 1),
                        NSColor(srgbRed: 28 / 255, green: 31 / 255, blue: 41 / 255, alpha: 1)])?
        .draw(in: bodyRect, angle: -90)

    // 星：几十颗，别多，别亮
    for _ in 0..<54 {
        let sx = bodyRect.minX + rnd() * bodyRect.width
        let sy = 560 + rnd() * 340
        let r = 0.9 + rnd() * 1.5
        NSColor(white: 1, alpha: 0.06 + rnd() * 0.14).setFill()
        NSBezierPath(ovalIn: NSRect(x: sx - r, y: sy - r, width: r * 2, height: r * 2)).fill()
    }

    // 月亮：接近满月，右上被吃掉一小口
    let moonC = NSPoint(x: 352, y: 752)
    let moonR: CGFloat = 118
    let cs = CGColorSpaceCreateDeviceRGB()
    let haloColors = [CGColor(colorSpace: cs, components: [1, 0.98, 0.93, 0.20])!,
                      CGColor(colorSpace: cs, components: [1, 0.98, 0.93, 0.06])!,
                      CGColor(colorSpace: cs, components: [1, 0.98, 0.93, 0])!] as CFArray
    if let halo = CGGradient(colorsSpace: cs, colors: haloColors, locations: [0, 0.45, 1]) {
        ctx.cgContext.drawRadialGradient(halo,
                                         startCenter: CGPoint(x: moonC.x, y: moonC.y), startRadius: moonR * 0.85,
                                         endCenter: CGPoint(x: moonC.x, y: moonC.y), endRadius: 350,
                                         options: [.drawsBeforeStartLocation])
    }
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(ovalIn: NSRect(x: moonC.x - moonR, y: moonC.y - moonR,
                                width: moonR * 2, height: moonR * 2)).addClip()
    NSColor(srgbRed: 244 / 255, green: 240 / 255, blue: 228 / 255, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: moonC.x - moonR, y: moonC.y - moonR,
                                width: moonR * 2, height: moonR * 2)).fill()
    // 月面极轻的斑驳，别做陨石坑
    for _ in 0..<26 {
        let a = rnd() * Double.pi * 2
        let d = rnd().squareRoot() * moonR * 0.85
        let px = moonC.x + cos(a) * d
        let py = moonC.y + sin(a) * d
        let r = 6 + rnd() * 20
        NSColor(white: 0.72, alpha: 0.05 + rnd() * 0.05).setFill()
        NSBezierPath(ovalIn: NSRect(x: px - r, y: py - r, width: r * 2, height: r * 2)).fill()
    }
    NSGraphicsContext.restoreGraphicsState()

    // ── 城墙 ──
    let wallTop: CGFloat = 400
    let toothTop: CGFloat = 475
    // 垛口：齿宽 140、缝宽 76，旗杆正好立在第三枚齿上
    let toothSegs: [(CGFloat, CGFloat)] = [(100, 240), (328, 468), (556, 696), (784, 924)]
    let gapSegs: [(CGFloat, CGFloat)] = [(240, 328), (468, 556), (696, 784)]
    let brickW: CGFloat = 96, brickH: CGFloat = 37.5, mortar: CGFloat = 4

    NSGraphicsContext.saveGraphicsState()
    let wallClip = NSBezierPath(rect: NSRect(x: bodyRect.minX, y: bodyRect.minY,
                                             width: bodyRect.width, height: wallTop - bodyRect.minY))
    for (t0, t1) in toothSegs {
        wallClip.append(NSBezierPath(rect: NSRect(x: t0, y: wallTop, width: t1 - t0, height: toothTop - wallTop)))
    }
    wallClip.addClip()

    // 砖缝底色
    NSColor(srgbRed: 26 / 255, green: 26 / 255, blue: 31 / 255, alpha: 1).setFill()
    NSBezierPath(rect: NSRect(x: bodyRect.minX, y: bodyRect.minY,
                              width: bodyRect.width, height: toothTop - bodyRect.minY)).fill()

    var row = 0
    var by = bodyRect.minY
    while by < toothTop - 2 {
        let shift: CGFloat = (row % 2 == 0) ? 0 : (brickW + mortar) / 2
        var bx = bodyRect.minX - shift - brickW
        while bx < bodyRect.maxX {
            let h = min(brickH, toothTop - by - mortar)
            if h > 6 {
                // 宽度带一点不齐，砖墙才不会像瓷砖
                let rw = brickW - mortar + (rnd() - 0.5) * 5
                let r = NSRect(x: bx + mortar / 2, y: by + mortar / 2,
                               width: rw, height: h - mortar / 2)
                let base = 0.150 + rnd() * 0.135
                // 中性偏冷的水泥灰砖：三点差异极小，只有一点点冷，不往蓝里跑
                NSColor(srgbRed: base * 0.98, green: base * 1.00, blue: base * 1.06, alpha: 1).setFill()
                NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5).fill()
                // 四道棱：光从左上 → 上棱与左棱受光，下棱与右棱背光。
                // 凸起感全靠这四道，不是靠砖面铺渐变。
                NSColor(white: 1, alpha: 0.065).setFill()
                NSBezierPath(rect: NSRect(x: r.minX, y: r.maxY - 2, width: r.width, height: 2)).fill()
                NSColor(white: 1, alpha: 0.035).setFill()
                NSBezierPath(rect: NSRect(x: r.minX, y: r.minY, width: 2, height: r.height)).fill()
                NSColor(white: 0, alpha: 0.17).setFill()
                NSBezierPath(rect: NSRect(x: r.minX, y: r.minY, width: r.width, height: 2.5)).fill()
                NSColor(white: 0, alpha: 0.075).setFill()
                NSBezierPath(rect: NSRect(x: r.maxX - 3, y: r.minY, width: 3, height: r.height)).fill()
                // 砖面自身的斑：一小片偏深或偏浅，破坏"每块一样"的秩序
                let bq = 1
                for _ in 0..<bq {
                    let sx = r.minX + rnd() * r.width
                    let sy = r.minY + rnd() * r.height
                    let sr = 4 + rnd() * 12
                    NSColor(white: rnd() > 0.45 ? 0 : 1, alpha: 0.016 + rnd() * 0.022).setFill()
                    NSBezierPath(ovalIn: NSRect(x: sx - sr, y: sy - sr, width: sr * 2, height: sr * 2)).fill()
                }

            }
            bx += brickW + mortar
        }
        by += brickH
        row += 1
    }

    // 砖面颗粒：石头的糙感靠这个，别用大斑点
    for _ in 0..<20000 {
        let px = bodyRect.minX + rnd() * bodyRect.width
        let py = bodyRect.minY + rnd() * (toothTop - bodyRect.minY)
        let r = 0.4 + rnd() * 1.5
        let a = 0.018 + rnd() * 0.045
        if rnd() > 0.48 {
            NSColor(white: 1, alpha: a).setFill()
        } else {
            NSColor(white: 0, alpha: a).setFill()
        }
        NSBezierPath(ovalIn: NSRect(x: px - r, y: py - r, width: r * 2, height: r * 2)).fill()
    }

    // 旧的痕迹：几片大而淡的暗污，砖墙才不会像刚砌好的
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: NSRect(x: bodyRect.minX, y: bodyRect.minY,
                              width: bodyRect.width, height: wallTop - bodyRect.minY)).addClip()
    for _ in 0..<11 {
        let px = bodyRect.minX + rnd() * bodyRect.width
        let py = bodyRect.minY + rnd() * (toothTop - bodyRect.minY)
        let rw = 220 + rnd() * 260
        let rh = 120 + rnd() * 190
        NSColor(white: 0, alpha: 0.030 + rnd() * 0.040).setFill()
        NSBezierPath(ovalIn: NSRect(x: px, y: py, width: rw, height: rh)).fill()
    }
    NSGraphicsContext.restoreGraphicsState()

    // 侧光：整面墙左亮右暗，压住"平涂感"
    if let side = NSGradient(colors: [NSColor(white: 1, alpha: 0.045), NSColor(white: 1, alpha: 0),
                                      NSColor(white: 0, alpha: 0.11)]) {
        side.draw(in: NSRect(x: bodyRect.minX, y: bodyRect.minY,
                             width: bodyRect.width, height: toothTop - bodyRect.minY),
                  angle: -45)
    }
    // 斑驳：明暗各一半的大块，把平滑的侧光打散，墙才不是塑料板
    for _ in 0..<22 {
        let px = bodyRect.minX + rnd() * bodyRect.width
        let py = bodyRect.minY + rnd() * (toothTop - bodyRect.minY)
        let rw = 200 + rnd() * 240
        let rh = 110 + rnd() * 150
        let light = rnd() > 0.42
        NSColor(white: light ? 1 : 0, alpha: 0.009 + rnd() * 0.013).setFill()
        NSBezierPath(ovalIn: NSRect(x: px, y: py, width: rw, height: rh)).fill()
    }
    NSGraphicsContext.restoreGraphicsState()

    // 墙顶不再铺压顶石：最上一排砖的顶棱就是墙顶，
    // 但要给这排砖的顶边一道明确的收口光，否则墙像没砌完就断了。
    NSColor(white: 1, alpha: 0.22).setFill()
    for (t0, t1) in toothSegs {
        NSBezierPath(rect: NSRect(x: t0, y: toothTop - 3, width: t1 - t0, height: 3)).fill()
    }
    for (g0, g1) in gapSegs {
        NSBezierPath(rect: NSRect(x: g0, y: wallTop - 3, width: g1 - g0, height: 3)).fill()
    }
    // 齿的竖侧面：光在左上，朝右的那面本来就该沉下去
    for (t0, t1) in toothSegs {
        if let eg = NSGradient(colors: [NSColor(white: 0, alpha: 0), NSColor(white: 0, alpha: 0.26)]) {
            eg.draw(in: NSBezierPath(rect: NSRect(x: t1 - 12, y: wallTop, width: 12, height: toothTop - wallTop)),
                    angle: 0)
        }
        NSColor(white: 0, alpha: 0.22).setFill()
        NSBezierPath(rect: NSRect(x: t1 - 3, y: wallTop, width: 3, height: toothTop - wallTop)).fill()
    }

    // ── 旗 ──
    let poleX: CGFloat = 626
    let poleTop: CGFloat = 610
    let poleBottom: CGFloat = toothTop - 14
    NSColor(srgbRed: 30 / 255, green: 30 / 255, blue: 34 / 255, alpha: 1).setFill()
    NSBezierPath(rect: NSRect(x: poleX - 8, y: poleBottom, width: 16, height: poleTop - poleBottom)).fill()
    NSColor(white: 1, alpha: 0.16).setFill()
    NSBezierPath(rect: NSRect(x: poleX - 8, y: poleBottom, width: 4, height: poleTop - poleBottom)).fill()
    // 杆顶球头
    NSColor(srgbRed: 42 / 255, green: 42 / 255, blue: 47 / 255, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: poleX - 13, y: poleTop - 9, width: 26, height: 26)).fill()

    // 旗面：规整三角旗，尖端朝右，边略有一点点弧度（不做波浪）
    let fw: CGFloat = 138, fh: CGFloat = 80
    let flag = NSBezierPath()
    flag.move(to: NSPoint(x: poleX + 4, y: poleTop - 3))
    flag.line(to: NSPoint(x: poleX + fw, y: poleTop - fh * 0.5))
    flag.line(to: NSPoint(x: poleX + 4, y: poleTop - fh + 3))
    flag.close()
    NSColor(srgbRed: 110 / 255, green: 51 / 255, blue: 46 / 255, alpha: 1).setFill()
    flag.fill()
    // 旗面褶皱：两道竖向明暗，方向跟着旗面走
    NSGraphicsContext.saveGraphicsState()
    flag.addClip()
    // 直边三角没有布褶可挂，只做一道横向受光：靠杆一侧亮、往尖渐暗
    NSGradient(colors: [NSColor(white: 1, alpha: 0.11), NSColor(white: 1, alpha: 0.02),
                        NSColor(white: 0, alpha: 0.18)])?
        .draw(in: NSRect(x: poleX, y: poleTop - fh, width: fw, height: fh), angle: 0)
    // 旗面下缘一道暗边，旗才不是贴在天空上
    NSColor(white: 0, alpha: 0.20).setFill()
    NSBezierPath(rect: NSRect(x: poleX, y: poleTop - fh - 4, width: fw, height: 6)).fill()

    NSGraphicsContext.restoreGraphicsState()

    // 内描边
    (NSColor(white: 1, alpha: 0.09)).setStroke()
    let border2 = NSBezierPath(roundedRect: bodyRect.insetBy(dx: 1.5, dy: 1.5),
                               xRadius: 183, yRadius: 183)
    border2.lineWidth = 3
    border2.stroke()

    NSGraphicsContext.restoreGraphicsState()
} else {
    // HDR：一张高饱和风景。左半去饱和、右半原色，中缝一根白线 + 圆拉手——
    // 直接读作"这扇窗开没开"。不做显示器，屏幕上再写 HDR 在 16px 下必糊。
    let body = NSBezierPath(roundedRect: bodyRect, xRadius: 185, yRadius: 185)

    // 确定性伪随机：同一 i 每次给同一个值，左右两半的倒影才会是同一张图
    func hsh(_ i: Int, _ k: Int) -> CGFloat {
        let v = sin(Double(i) * 12.9898 + Double(k) * 78.233) * 43758.5453
        return CGFloat(v - floor(v))
    }

    // 饱和度映射：sat=1 原色，sat=0 灰
    func mix(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ sat: CGFloat) -> NSColor {
        let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return NSColor(srgbRed: l + (r - l) * sat,
                       green: l + (g - l) * sat,
                       blue: l + (b - l) * sat, alpha: 1)
    }

    func drawScene(_ sat: CGFloat) {
        // 天空：深紫 → 橙红 → 金
        NSGradient(colors: [mix(0.32, 0.20, 0.50, sat),
                            mix(0.80, 0.30, 0.24, sat),
                            mix(0.99, 0.72, 0.32, sat)])?
            .draw(in: NSRect(x: 100, y: 400, width: 824, height: 524), angle: -90)

        // 太阳 + 光晕
        let sc = NSPoint(x: 500, y: 508)
        let sr: CGFloat = 104
        if let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                 colors: [mix(1, 0.93, 0.62, sat).cgColor,
                                          mix(1, 0.80, 0.45, sat).withAlphaComponent(0).cgColor] as CFArray,
                                 locations: [0, 1]) {
            ctx.cgContext.drawRadialGradient(glow, startCenter: sc, startRadius: sr * 0.9,
                                             endCenter: sc, endRadius: sr * 3.2,
                                             options: .drawsBeforeStartLocation)
        }
        mix(1.0, 0.95, 0.74, sat).setFill()
        NSBezierPath(ovalIn: NSRect(x: sc.x - sr, y: sc.y - sr, width: sr * 2, height: sr * 2)).fill()

        // 远山剪影
        mix(0.30, 0.18, 0.34, sat).setFill()
        let far = NSBezierPath()
        far.move(to: NSPoint(x: 100, y: 400))
        far.line(to: NSPoint(x: 100, y: 452))
        far.curve(to: NSPoint(x: 300, y: 430), controlPoint1: NSPoint(x: 160, y: 500),
                  controlPoint2: NSPoint(x: 240, y: 460))
        far.curve(to: NSPoint(x: 470, y: 472), controlPoint1: NSPoint(x: 370, y: 402),
                  controlPoint2: NSPoint(x: 400, y: 502))
        far.curve(to: NSPoint(x: 660, y: 426), controlPoint1: NSPoint(x: 540, y: 442),
                  controlPoint2: NSPoint(x: 600, y: 394))
        far.curve(to: NSPoint(x: 924, y: 468), controlPoint1: NSPoint(x: 740, y: 458),
                  controlPoint2: NSPoint(x: 840, y: 508))
        far.line(to: NSPoint(x: 924, y: 400))
        far.close()
        far.fill()

        // 水面
        NSGradient(colors: [mix(0.42, 0.22, 0.35, sat), mix(0.15, 0.09, 0.22, sat)])?
            .draw(in: NSRect(x: 100, y: 100, width: 824, height: 300), angle: -90)

        // 太阳倒影：一柱亮，逐层打碎
        // 倒影：一层层横条，每层自己左右羽化、宽度随高度收窄，
        // 不能整块矩形加渐变——那样四条硬边会像贴了张纸上去。
        // 倒影：一个竖向渐变的椭圆，再裁到水面下。
        // 横向羽化交给椭圆本身——叠横条会在重叠处加倍，必出梯田。
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: 100, y: 100, width: 824, height: 300)).addClip()
        let col = mix(1, 0.80, 0.44, sat)
        let cs = CGColorSpaceCreateDeviceRGB()
        // 用透明图层做双向羽化：竖向渐变给出衰减，横向渐变以 destinationIn 乘上去裁边。
        // 直接拿椭圆当形状会让两侧露出弧线，读作"贴了个橄榄形"。
        ctx.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
        if let vertical = CGGradient(colorsSpace: cs,
                                     colors: [col.withAlphaComponent(0.88).cgColor,
                                              col.withAlphaComponent(0.30).cgColor,
                                              col.withAlphaComponent(0.0).cgColor] as CFArray,
                                     locations: [0, 0.42, 1]) {
            ctx.cgContext.drawLinearGradient(vertical,
                                             start: CGPoint(x: 500, y: 404),
                                             end: CGPoint(x: 500, y: 104), options: [])
        }
        ctx.cgContext.setBlendMode(.destinationIn)
        if let horiz = CGGradient(colorsSpace: cs,
                                  colors: [NSColor(white: 1, alpha: 0).cgColor,
                                           NSColor(white: 1, alpha: 1).cgColor,
                                           NSColor(white: 1, alpha: 0).cgColor] as CFArray,
                                  locations: [0, 0.5, 1]) {
            ctx.cgContext.drawLinearGradient(horiz,
                                             start: CGPoint(x: 368, y: 0),
                                             end: CGPoint(x: 632, y: 0),
                                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.cgContext.setBlendMode(.normal)
        ctx.cgContext.endTransparencyLayer()
        // 波纹：两三道极轻的暗横纹，只用来打断
        for i in 0..<4 {
            let y = 132 + CGFloat(i) * 62 + hsh(i, 5) * 14
            NSColor(white: 0, alpha: 0.06).setFill()
            NSBezierPath(rect: NSRect(x: 396, y: y, width: 216, height: 4 + hsh(i, 6) * 4)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    NSGraphicsContext.saveGraphicsState()
    body.addClip()

    // 右半：原色
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: NSRect(x: 512, y: 100, width: 412, height: 824)).addClip()
    drawScene(1.0)
    NSGraphicsContext.restoreGraphicsState()

    // 左半：留下的那一点饱和是为了不变成死灰
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: NSRect(x: 100, y: 100, width: 412, height: 824)).addClip()
    drawScene(CGFloat(Double(ProcessInfo.processInfo.environment["LEFT_SAT"] ?? "") ?? 0.28))
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.restoreGraphicsState()

    // 中缝
    NSColor(white: 1, alpha: 0.90).setFill()
    NSBezierPath(rect: NSRect(x: 510.5, y: 100, width: 3, height: 824)).fill()

    // 拉手
    let knobR: CGFloat = 46
    let knob = NSPoint(x: 512, y: 706)
    let sh = NSShadow()
    sh.shadowColor = NSColor(white: 0, alpha: 0.30)
    sh.shadowBlurRadius = 18
    sh.shadowOffset = NSSize(width: 0, height: -8)
    NSGraphicsContext.saveGraphicsState()
    sh.set()
    NSColor(white: 1, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: knob.x - knobR, y: knob.y - knobR,
                                width: knobR * 2, height: knobR * 2)).fill()
    NSGraphicsContext.restoreGraphicsState()

    // 拉手留白：圆本身就是手柄，塞符号只会被读成播放/暂停键

    // 边缘收一道暗，白底边缘才不飘
    (NSColor(white: 0, alpha: 0.10)).setStroke()
    let edge = NSBezierPath(roundedRect: bodyRect.insetBy(dx: 1.5, dy: 1.5),
                            xRadius: 183, yRadius: 183)
    edge.lineWidth = 3
    edge.stroke()
}

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("png encode failed\n".data(using: .utf8)!)
    exit(3)
}
do {
    try png.write(to: outURL)
    print("ok \(outURL.path)")
} catch {
    FileHandle.standardError.write("write failed: \(error)\n".data(using: .utf8)!)
    exit(4)
}
