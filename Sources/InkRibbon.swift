import AppKit
import CoreGraphics

// MARK: - 变宽笔迹

/// 把「中心线 + 逐点压力」变成一条可一次性填充的外轮廓。
///
/// 做法：先用向心 Catmull-Rom 把稀疏采样点细分到亚像素级，再按压力算每个采样点的线宽，
/// 沿法线向两侧偏移得到左右两条边，端点补半圆，最后**一次 fill**。
///
/// 为什么是填充而不是分段描边：
/// 分段描边（每段一条 round-cap 的线）在宽度变化的分界处会让两个圆形端头叠加，
/// 手写折角处会出现「关节鼓包 + 内侧缺口」；半透明的荧光笔还会在重叠处叠深。
/// 一次 fill 的轮廓没有接缝，重叠也不会变色。
struct InkRibbon {

    /// 完整轮廓（已含两端圆头）
    var path: CGPath
    var bounds: CGRect

    // MARK: 构建

    static func build(points: [CGPoint], pressures: [CGFloat],
                      baseWidth: CGFloat, tool: Tool) -> InkRibbon? {
        guard !points.isEmpty, baseWidth > 0 else { return nil }

        // 压力数组缺失或长度不符时按中等压力补齐，保证与点一一对应
        let prs: [CGFloat] = points.indices.map { i in
            pressures.indices.contains(i) ? min(max(pressures[i], 0), 1) : 0.5
        }

        // 间距只跟「曲线的可信度」有关，跟线宽关系不大；
        // 光滑靠下面的三次贝塞尔轮廓，不靠堆采样点（堆点会让每帧填充变慢）。
        // 旧值 max(1.8, w*0.45) + 折线连接 = 多边形边缘，细笔尤其明显。
        let step = max(2.5, min(3.6, baseWidth * 0.38))
        var (samples, samplePressures) = resample(points, prs, step: step)

        // 输入点自身带像素级抖动（鼠标、触控板尤其明显），会被曲线原样放大成边缘毛刺。
        // 细分后做一轮轻低通，把高频抖抹掉；只动中间点，起笔与收锋的切线保持原样。
        smoothPoints(&samples)

        if samples.count == 1 {
            // 单点 = 圆点，用一个极短线段让圆头画出来
            samples.append(CGPoint(x: samples[0].x + 0.01, y: samples[0].y))
            samplePressures.append(samplePressures[0])
        }

        guard samples.count >= 2 else { return nil }

        // 逐点线宽
        var widths = samplePressures.map { baseWidth * InkPressure.widthScale($0, tool: tool) }
        smoothWidths(&widths)

        let path = outline(samples: samples, widths: widths)

        var box = CGRect.null
        let maxW = widths.max() ?? baseWidth
        for s in samples {
            box = box.union(CGRect(x: s.x, y: s.y, width: 0, height: 0))
        }
        box = box.insetBy(dx: -maxW, dy: -maxW)

        return InkRibbon(path: path, bounds: box)
    }

    // MARK: 轮廓

    /// 左右偏移 + 两端半圆，合成**一条**闭合轮廓。
    ///
    /// 必须是一条连续子路径：分成两条（左右各一条）再 fill 时，
    /// 零面积的折线互相抵消，墨迹会碎成几段甚至整段消失。
    private static func outline(samples: [CGPoint], widths: [CGFloat]) -> CGPath {
        let n = samples.count
        let half = widths.map { max($0, 0.4) / 2 }

        var offsets: [CGPoint] = []
        offsets.reserveCapacity(n)

        for i in 0..<n {
            let prev = samples[max(i - 1, 0)]
            let next = samples[min(i + 1, n - 1)]
            var tx = next.x - prev.x
            var ty = next.y - prev.y
            let len = hypot(tx, ty)
            if len > 1e-6 { tx /= len; ty /= len } else { tx = 1; ty = 0 }

            var nx = -ty
            var ny = tx

            // 折角处两段法线不一致，取平分线并按 1/cos(半角) 放大，
            // 否则外轮廓在拐角内侧会缺一块（看起来像被咬掉）
            if i > 0 && i < n - 1 {
                var ax = samples[i].x - samples[i - 1].x
                var ay = samples[i].y - samples[i - 1].y
                var bx = samples[i + 1].x - samples[i].x
                var by = samples[i + 1].y - samples[i].y
                let la = hypot(ax, ay)
                let lb = hypot(bx, by)
                if la > 1e-6 && lb > 1e-6 {
                    ax /= la; ay /= la
                    bx /= lb; by /= lb
                    let n0x = -ay, n0y = ax
                    let n1x = -by, n1y = bx
                    var mx = n0x + n1x
                    var my = n0y + n1y
                    let lm = hypot(mx, my)
                    if lm > 1e-6 {
                        mx /= lm; my /= lm
                        let dot = mx * n0x + my * n0y
                        let scale = 1 / max(dot, 0.5)      // 尖角限长 2×
                        nx = mx * scale
                        ny = my * scale
                    }
                }
            }

            offsets.append(CGPoint(x: nx * half[i], y: ny * half[i]))
        }

        func leftPoint(_ i: Int) -> CGPoint {
            CGPoint(x: samples[i].x + offsets[i].x, y: samples[i].y + offsets[i].y)
        }
        func rightPoint(_ i: Int) -> CGPoint {
            CGPoint(x: samples[i].x - offsets[i].x, y: samples[i].y - offsets[i].y)
        }

        // 单点（轻点一下）：直接画圆点。
        // 交给 Catmull-Rom 处理一个 0.01pt 长的退化线段会在极小尺度上数值不稳。
        if n == 2 && hypot(samples[1].x - samples[0].x, samples[1].y - samples[0].y) < 0.5 {
            let r = half[0]
            return CGPath(ellipseIn: CGRect(x: samples[0].x - r, y: samples[0].y - r,
                                            width: r * 2, height: r * 2),
                          transform: nil)
        }

        let left = (0..<n).map(leftPoint)
        let right = (0..<n).map(rightPoint)

        let path = CGMutablePath()
        appendSmooth(left, to: path, move: true)

        // 末端（第 n-1 点）半圆：从左边界绕到右边界
        path.addArc(center: samples[n - 1], radius: half[n - 1],
                    startAngle: atan2(offsets[n - 1].y, offsets[n - 1].x),
                    endAngle: atan2(-offsets[n - 1].y, -offsets[n - 1].x),
                    clockwise: true)

        appendSmooth(Array(right.reversed()), to: path, move: false)

        // 起端半圆：从右边界绕回左边界（必须绕向后侧，绕向朝前会切进笔画里）
        path.addArc(center: samples[0], radius: half[0],
                    startAngle: atan2(-offsets[0].y, -offsets[0].x),
                    endAngle: atan2(offsets[0].y, offsets[0].x),
                    clockwise: true)

        path.closeSubpath()
        return path
    }

    /// 把一串边界点连成 C1 光滑曲线。
    ///
    /// 用向心 Catmull-Rom 转三次贝塞尔：每两点之间只有一个 cubic 元素，
    /// 比「细分 + addLine」元素更少（填充更快）、表面完全无折角。
    private static func appendSmooth(_ pts: [CGPoint], to path: CGMutablePath, move: Bool) {
        let n = pts.count
        guard n >= 2 else { return }
        if move { path.move(to: pts[0]) } else { path.addLine(to: pts[0]) }

        for i in 0..<(n - 1) {
            // 端点补镜像虚拟点，避免首末段切线乱拐打出小钩
            let p0 = i > 0 ? pts[i - 1]
                           : CGPoint(x: pts[0].x * 2 - pts[1].x, y: pts[0].y * 2 - pts[1].y)
            let p1 = pts[i]
            let p2 = pts[i + 1]
            let p3 = i + 2 < n ? pts[i + 2]
                              : CGPoint(x: p2.x * 2 - p1.x, y: p2.y * 2 - p1.y)
            let (c1, c2) = catmullToBezier(p0, p1, p2, p3)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
    }

    /// 向心 Catmull-Rom（α=0.5）→ 三次贝塞尔的两个控制点。
    /// 公式见 Yuksel et al., "On the Parameterization of Catmull-Rom Curves"。
    private static func catmullToBezier(_ p0: CGPoint, _ p1: CGPoint,
                                        _ p2: CGPoint, _ p3: CGPoint) -> (CGPoint, CGPoint) {
        func span(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            max(pow(hypot(b.x - a.x, b.y - a.y), 0.5), 1e-2)
        }
        let d1 = span(p0, p1)
        let d2 = span(p1, p2)
        let d3 = span(p2, p3)

        let ka = 2 * d1 * d1 + 3 * d1 * d2 + d2 * d2
        let kb = 3 * d1 * (d1 + d2)
        let c1 = CGPoint(x: (d1 * d1 * p2.x - d2 * d2 * p0.x + ka * p1.x) / kb,
                         y: (d1 * d1 * p2.y - d2 * d2 * p0.y + ka * p1.y) / kb)

        let kc = 2 * d3 * d3 + 3 * d3 * d2 + d2 * d2
        let kd = 3 * d3 * (d3 + d2)
        let c2 = CGPoint(x: (d3 * d3 * p1.x - d2 * d2 * p3.x + kc * p2.x) / kd,
                         y: (d3 * d3 * p1.y - d2 * d2 * p3.y + kc * p2.y) / kd)
        return (c1, c2)
    }

    // MARK: 细分

    private static func resample(_ pts: [CGPoint], _ prs: [CGFloat],
                                 step: CGFloat) -> ([CGPoint], [CGFloat]) {
        guard pts.count > 2 else {
            if pts.count == 1 { return (pts, prs) }
            // 两个点：按长度补几个点，让线宽变化有地方落
            let a = pts[0], b = pts[1]
            let n = max(1, min(24, Int(hypot(b.x - a.x, b.y - a.y) / step)))
            var out: [CGPoint] = [a]
            var outp: [CGFloat] = [prs[0]]
            for k in 1...n {
                let t = CGFloat(k) / CGFloat(n)
                out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                outp.append(prs[0] + (prs[1] - prs[0]) * t)
            }
            return (out, outp)
        }

        var out: [CGPoint] = [pts[0]]
        var outp: [CGFloat] = [prs[0]]

        for i in 0..<(pts.count - 1) {
            let p1 = pts[i]
            let p2 = pts[i + 1]
            // 端点用「镜像虚拟点」而不是重复首尾点：
            // 重复点会让起笔/收笔处切线乱拐，出现往外鼓的小钩
            let p0: CGPoint = i == 0
                ? CGPoint(x: p1.x * 2 - p2.x, y: p1.y * 2 - p2.y)
                : pts[i - 1]
            let p3: CGPoint = i + 2 >= pts.count
                ? CGPoint(x: p2.x * 2 - p1.x, y: p2.y * 2 - p1.y)
                : pts[i + 2]

            let chord = hypot(p2.x - p1.x, p2.y - p1.y)
            // 单段上限 96：正常笔速下够密（0.5pt 间距）；快速长甩时退化成 1pt 左右，
            // 也不至于把一个事件切成几百段让整笔点数爆炸。
            let n = max(1, min(96, Int((chord / step).rounded(.up))))
            let k = knots(p0, p1, p2, p3)
            for stepIndex in 1...n {
                let f = CGFloat(stepIndex) / CGFloat(n)
                let t = k.t1 + (k.t2 - k.t1) * f
                out.append(centripetal(p0, p1, p2, p3, k, t))
                outp.append(prs[i] + (prs[i + 1] - prs[i]) * f)
            }
        }
        return (out, outp)
    }

    // MARK: 向心 Catmull-Rom（centripetal, α = 0.5）

    /// 采样点疏密不均是手写的常态（慢写密集、快甩稀疏）。
    /// 均匀 Catmull-Rom 在这种输入下会在急转弯处过冲、打出小圈，
    /// 写汉字时尤其明显；向心参数化可以证明不会产生尖点与自交。
    private static func knots(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint)
        -> (t0: CGFloat, t1: CGFloat, t2: CGFloat, t3: CGFloat) {
        func d(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            max(sqrt(hypot(b.x - a.x, b.y - a.y)), 0.0001)
        }
        let t1 = d(p0, p1)
        let t2 = t1 + d(p1, p2)
        let t3 = t2 + d(p2, p3)
        return (0, t1, t2, t3)
    }

    private static func centripetal(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint,
                                    _ k: (t0: CGFloat, t1: CGFloat, t2: CGFloat, t3: CGFloat),
                                    _ t: CGFloat) -> CGPoint {
        func mix(_ a: CGPoint, _ b: CGPoint, _ wa: CGFloat, _ wb: CGFloat) -> CGPoint {
            CGPoint(x: a.x * wa + b.x * wb, y: a.y * wa + b.y * wb)
        }
        let a1 = mix(p0, p1, (k.t1 - t) / (k.t1 - k.t0), (t - k.t0) / (k.t1 - k.t0))
        let a2 = mix(p1, p2, (k.t2 - t) / (k.t2 - k.t1), (t - k.t1) / (k.t2 - k.t1))
        let a3 = mix(p2, p3, (k.t3 - t) / (k.t3 - k.t2), (t - k.t2) / (k.t3 - k.t2))
        let b1 = mix(a1, a2, (k.t2 - t) / (k.t2 - k.t0), (t - k.t0) / (k.t2 - k.t0))
        let b2 = mix(a2, a3, (k.t3 - t) / (k.t3 - k.t1), (t - k.t1) / (k.t3 - k.t1))
        return mix(b1, b2, (k.t2 - t) / (k.t2 - k.t1), (t - k.t1) / (k.t2 - k.t1))
    }

    /// 细分后的位置低通（1-6-1，很轻）。只动中间点：首末各两点保持原样，
    /// 起笔方向和收锋那个尖必须原封不动，否则端头会缩成钝角。
    /// 权重取 1-6-1 而不是 1-2-1：手写要保住「7」的折点、「口」的直角，
    /// 只压掉亚像素抖动就够了。
    private static func smoothPoints(_ p: inout [CGPoint]) {
        guard p.count > 4 else { return }
        var out = p
        for i in 2..<(p.count - 2) {
            out[i] = CGPoint(x: (p[i - 1].x + p[i].x * 6 + p[i + 1].x) / 8,
                             y: (p[i - 1].y + p[i].y * 6 + p[i + 1].y) / 8)
        }
        p = out
    }

    /// 三点滑动平均：手压抖动会让边缘出现毛刺，抹一下
    private static func smoothWidths(_ w: inout [CGFloat]) {
        guard w.count > 2 else { return }
        var out = w
        for i in 1..<(w.count - 1) {
            out[i] = (w[i - 1] + w[i] * 2 + w[i + 1]) / 4
        }
        w = out
    }

    // MARK: 绘制

    static func draw(_ ribbon: InkRibbon, color: NSColor, alpha: CGFloat, ctx: CGContext) {
        ctx.saveGState()
        // 显式打开抗锯齿：填充路径默认是开的，但上下文状态会被别处改过
        // （文字、箭头、激光笔都复用同一个上下文），这里不依赖默认值。
        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        let solid = (color.usingColorSpace(.sRGB) ?? color).withAlphaComponent(alpha)
        ctx.setFillColor(solid.cgColor)
        ctx.addPath(ribbon.path)
        ctx.fillPath(using: .winding)
        ctx.restoreGState()
    }
}

// MARK: - 缓存

/// 已完成的笔画每帧都要重绘，几何算一次就够。
///
/// 但**正在书写的那一笔**每帧都在变长，它的 id 又不会变（同一笔），
/// 所以缓存必须自己校验几何是否还对应当前的点/压力数据——
/// 只按 id 命中会让整笔永远停在起笔那一帧（用户看到的就是"只画出一个点"）。
/// 橡皮把一笔切断时会生成新 id，旧条目自然淘汰。
final class RibbonCache {
    static let shared = RibbonCache()

    private struct Entry {
        var pointCount: Int
        var pressureCount: Int
        var width: CGFloat
        var tool: Tool
        var ribbon: InkRibbon
    }

    private var map: [UUID: Entry] = [:]
    private var order: [UUID] = []
    private let limit = 900

    func ribbon(for stroke: Stroke) -> InkRibbon? {
        if let hit = map[stroke.id],
           hit.pointCount == stroke.points.count,
           hit.pressureCount == stroke.pressures.count,
           hit.width == stroke.width,
           hit.tool == stroke.tool {
            return hit.ribbon
        }
        guard let made = InkRibbon.build(points: stroke.points, pressures: stroke.pressures,
                                         baseWidth: stroke.width, tool: stroke.tool) else { return nil }
        let fresh = Entry(pointCount: stroke.points.count,
                          pressureCount: stroke.pressures.count,
                          width: stroke.width,
                          tool: stroke.tool,
                          ribbon: made)
        if map[stroke.id] == nil { order.append(stroke.id) }
        map[stroke.id] = fresh
        if order.count > limit {
            let drop = order.count - limit
            for id in order.prefix(drop) { map[id] = nil }
            order.removeFirst(drop)
        }
        return made
    }

    func invalidate(_ id: UUID) {
        map[id] = nil
        if let i = order.firstIndex(of: id) { order.remove(at: i) }
    }

    func removeAll() {
        map.removeAll()
        order.removeAll()
    }
}
