import AppKit

// MARK: - 压感模式

enum PressureMode: Int {
    /// 有数位板用真实笔压，没有则用运笔速度模拟（快则细、慢则粗）
    case auto = 0
    /// 恒定线宽，不做任何压感处理
    case constant = 1

    var title: String {
        switch self {
        case .auto:     return "自动（笔压 / 运笔速度）"
        case .constant: return "恒定线宽"
        }
    }
}

// MARK: - 压力 → 线宽

enum InkPressure {

    /// 压力（0…1）换算成线宽倍率。
    /// 0.5 压力附近倍率约等于 1（等于用户选的粗细），重压略粗、轻压略细。
    static func widthScale(_ pressure: CGFloat, tool: Tool) -> CGFloat {
        let p = min(max(pressure, 0), 1)
        // 提亮低压力段：人手轻压占多数，线性映射会让整条笔迹偏细
        let curve = pow(p, 0.72)
        let (lo, hi): (CGFloat, CGFloat) =
            tool == .highlighter ? (0.90, 1.08) : (0.52, 1.32)
        let mid = (lo + hi) / 2
        let amp = (hi - lo) / 2
        return mid + (curve - 0.5) * 2 * amp
    }
}

// MARK: - 采样器

/// 一次落笔过程中的压力采样：读数位板笔压，或用运笔速度模拟，
/// 再做时间自适应平滑，避免笔迹边缘发抖。
final class PressureSampler {

    /// 本次手势是否真的用到了数位板（用于提示用户当前压感来源）
    private(set) var usedTablet = false

    private let mode: PressureMode
    private let sensitivity: CGFloat

    private var smoothed: CGFloat = 1
    private var lastTime: TimeInterval = 0
    private var lastPoint: CGPoint = .zero
    private var sampleCount = 0
    /// 最近几帧的位移与耗时，用来算平均速度（单帧差分噪声太大）
    private var velocityWindow: [(d: CGFloat, t: CGFloat)] = []

    init(mode: PressureMode, sensitivity: CGFloat) {
        self.mode = mode
        self.sensitivity = sensitivity
    }

    // MARK: 采样

    func begin(at p: CGPoint, event: NSEvent) -> CGFloat {
        lastTime = event.timestamp
        lastPoint = p
        sampleCount = 1
        velocityWindow.removeAll(keepingCapacity: true)
        usedTablet = false
        let raw = measure(at: p, event: event)
        // 笔尖刚触纸时压力还没建立，从六成起，后续由 next() 追上来
        smoothed = raw * 0.62
        return remap(smoothed)
    }

    func next(at p: CGPoint, event: NSEvent) -> CGFloat {
        let raw = measure(at: p, event: event)
        let dt = max(event.timestamp - lastTime, 0.0005)
        // 时间常数 30ms：压得住抖动，又不至于让压感反应发木
        let a = min(max(1 - exp(-dt / 0.030), 0), 1)
        smoothed += (raw - smoothed) * a
        sampleCount += 1
        return remap(smoothed)
    }

    /// 收笔：末尾几点收锋，让笔迹有个自然的尖，而不是"被切断"
    func finish(_ pressures: inout [CGFloat]) {
        guard mode == .auto, pressures.count >= 2 else { return }
        let n = pressures.count
        let tail = min(3, n - 1)
        for k in 0..<tail {
            let i = n - tail + k
            pressures[i] *= 0.55 + 0.15 * CGFloat(k)   // 0.55 → 0.85
        }
    }

    // MARK: 取值

    private func measure(at p: CGPoint, event: NSEvent) -> CGFloat {
        let dt = max(event.timestamp - lastTime, 0.0005)
        let dist = hypot(p.x - lastPoint.x, p.y - lastPoint.y)
        lastTime = event.timestamp
        lastPoint = p

        guard mode == .auto else { return 1 }

        // 数位板：直接用笔压。用 subtype 判断，避免把普通鼠标误当成"压感为 0"。
        // 加一道保险：个别驱动会发 tablet 事件却给 0 压力，这种情况退回速度模拟，
        // 否则整条笔迹会被压成一条细线。
        if event.subtype == .tabletPoint, event.pressure > 0.005 {
            usedTablet = true
            return min(max(CGFloat(event.pressure), 0.02), 1)
        }

        // 普通鼠标 / 触控板：速度反推。220px/s 以下算慢（粗），2400px/s 以上算甩（细）
        //
        // 单帧 dist/dt 噪声极大：事件间隔不均匀、手抖、掉帧都会直接进分母，
        // 结果就是线宽「一段粗一段细」，边缘看成一圈波浪毛刺。
        // 改成最近 3 帧的总位移 / 总耗时，速度曲线平滑了，反应滞后仍在 50ms 内。
        velocityWindow.append((dist, CGFloat(dt)))
        if velocityWindow.count > 3 { velocityWindow.removeFirst() }
        let sumD = velocityWindow.reduce(0) { $0 + $1.d }
        let sumT = velocityWindow.reduce(0) { $0 + $1.t }
        let v = sumT > 0 ? sumD / sumT : 0
        let t = min(max((v - 220) / (2400 - 220), 0), 1)
        return 1.0 - 0.52 * t
    }

    /// 把灵敏度烘焙进压力值——这样旧笔迹不会因为之后改设置而变样
    private func remap(_ p: CGFloat) -> CGFloat {
        guard mode == .auto else { return 1 }
        let v = 0.5 + (p - 0.5) * sensitivity
        return min(max(v, 0.02), 1)
    }
}
