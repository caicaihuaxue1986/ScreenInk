import AppKit

// MARK: - 工具定义

enum Tool: Int, CaseIterable {
    case brush = 0      // 画笔
    case highlighter    // 荧光笔
    case line           // 直线
    case arrow          // 箭头
    case rect           // 矩形
    case ellipse        // 椭圆
    case text           // 文字
    case eraser         // 橡皮
    case laser          // 激光笔

    var title: String {
        switch self {
        case .brush:       return "画笔"
        case .highlighter: return "荧光笔"
        case .line:        return "直线"
        case .arrow:       return "箭头"
        case .rect:        return "矩形"
        case .ellipse:     return "椭圆"
        case .text:        return "文字"
        case .eraser:      return "橡皮"
        case .laser:       return "激光笔"
        }
    }

    var symbol: String {
        switch self {
        case .brush:       return "paintbrush.pointed.fill"
        case .highlighter: return "highlighter"
        case .line:        return "line.diagonal"
        case .arrow:       return "arrow.up.right"
        case .rect:        return "rectangle"
        case .ellipse:     return "circle"
        case .text:        return "textformat"
        case .eraser:      return "eraser.fill"
        case .laser:       return "record.circle"
        }
    }

    /// 键盘 1...9 对应
    var keyEquivalent: String {
        return "\(rawValue + 1)"
    }

    var isFreehand: Bool { self == .brush || self == .highlighter }
}

// MARK: - 调色板

let inkPalette: [NSColor] = [
    .white,
    NSColor(srgbRed: 0.62, green: 0.64, blue: 0.68, alpha: 1),
    .black,
    NSColor(srgbRed: 0.94, green: 0.27, blue: 0.24, alpha: 1),
    NSColor(srgbRed: 0.98, green: 0.56, blue: 0.11, alpha: 1),
    NSColor(srgbRed: 0.99, green: 0.83, blue: 0.18, alpha: 1),
    NSColor(srgbRed: 0.24, green: 0.76, blue: 0.36, alpha: 1),
    NSColor(srgbRed: 0.10, green: 0.72, blue: 0.68, alpha: 1),
    NSColor(srgbRed: 0.16, green: 0.52, blue: 0.96, alpha: 1),
    NSColor(srgbRed: 0.55, green: 0.36, blue: 0.96, alpha: 1),
    NSColor(srgbRed: 0.94, green: 0.36, blue: 0.66, alpha: 1),
    NSColor(srgbRed: 0.62, green: 0.45, blue: 0.28, alpha: 1),
]

// MARK: - 一笔 / 一个图形

struct Stroke {
    /// 笔画身份。变宽笔迹的几何按 id 缓存，橡皮把一笔切断时要换新 id
    var id = UUID()
    var tool: Tool
    var color: NSColor
    var width: CGFloat
    var points: [CGPoint] = []
    /// 与 points 等长的压力值（0…1）。为空表示等宽笔迹（老数据 / 恒定线宽模式）
    var pressures: [CGFloat] = []
    var start: CGPoint
    var end: CGPoint
    var text: String = ""
    var fontSize: CGFloat = 28
    var alpha: CGFloat = 1

    init(tool: Tool, color: NSColor, width: CGFloat, start: CGPoint) {
        self.tool = tool
        self.color = color
        self.width = width
        self.start = start
        self.end = start
    }

    var sRGB: NSColor { color.usingColorSpace(.sRGB) ?? color }

    // MARK: 几何

    func rectBetween() -> CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    static func smoothPath(_ pts: [CGPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        guard let first = pts.first else { return path }
        if pts.count == 1 {
            path.move(to: first)
            path.line(to: CGPoint(x: first.x + 0.01, y: first.y))
            return path
        }
        if pts.count == 2 {
            path.move(to: pts[0])
            path.line(to: pts[1])
            return path
        }
        path.move(to: pts[0])
        for i in 0..<(pts.count - 1) {
            let p0 = pts[max(i - 1, 0)]
            let p1 = pts[i]
            let p2 = pts[i + 1]
            let p3 = pts[min(i + 2, pts.count - 1)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6.0, y: p1.y + (p2.y - p0.y) / 6.0)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6.0, y: p2.y - (p3.y - p1.y) / 6.0)
            path.curve(to: p2, controlPoint1: c1, controlPoint2: c2)
        }
        return path
    }

    func path() -> NSBezierPath {
        let p = NSBezierPath()
        switch tool {
        case .brush, .highlighter:
            p.append(Stroke.smoothPath(points))
        case .line, .arrow:
            p.move(to: start)
            p.line(to: end)
        case .rect:
            p.appendRect(rectBetween())
        case .ellipse:
            p.appendOval(in: rectBetween())
        case .text, .eraser, .laser:
            break
        }
        return p
    }

    func bounds() -> CGRect {
        if tool == .text {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold)
            ]
            let size = (text as NSString).size(withAttributes: attrs)
            return CGRect(x: start.x, y: start.y, width: max(size.width, 4), height: max(size.height, 4))
        }
        return path().bounds.insetBy(dx: -width, dy: -width)
    }

    // MARK: 绘制

    func draw(cacheGeometry: Bool = true) {
        switch tool {
        case .text:
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: sRGB
            ]
            NSAttributedString(string: text, attributes: attrs).draw(at: start)

        case .arrow:
            drawArrow()

        case .brush, .highlighter:
            // 手写统一走变宽管线（没有压力数据时按中等压力＝等宽画）；
            // 拿不到绘图上下文时退回旧的等宽路径
            if drawVariableWidth(cacheGeometry: cacheGeometry) { return }
            drawFixedWidth()

        default:
            drawFixedWidth()
        }
    }

    private func drawFixedWidth() {
        let p = path()
        guard !p.isEmpty else { return }
        p.lineWidth = width
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        sRGB.withAlphaComponent(alpha).setStroke()
        p.stroke()
    }

    @discardableResult
    private func drawVariableWidth(cacheGeometry: Bool) -> Bool {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        let ribbon = cacheGeometry
            ? RibbonCache.shared.ribbon(for: self)
            : InkRibbon.build(points: points, pressures: pressures, baseWidth: width, tool: tool)
        guard let ribbon = ribbon else { return false }
        InkRibbon.draw(ribbon, color: sRGB, alpha: alpha, ctx: ctx)
        return true
    }

    private func drawArrow() {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let len = sqrt(dx * dx + dy * dy)
        guard len > 1 else { return }
        let angle = atan2(dy, dx)

        let headLength = min(max(width * 3.2, 14), len * 0.62)
        let headHalf = max(width * 1.15, 5.0)
        let baseX = end.x - headLength * cos(angle)
        let baseY = end.y - headLength * sin(angle)

        let shaft = NSBezierPath()
        shaft.move(to: start)
        shaft.line(to: CGPoint(x: baseX, y: baseY))
        shaft.lineWidth = width
        shaft.lineCapStyle = .round
        sRGB.withAlphaComponent(alpha).setStroke()
        shaft.stroke()

        let head = NSBezierPath()
        head.move(to: end)
        head.line(to: CGPoint(x: baseX + headHalf * sin(angle), y: baseY - headHalf * cos(angle)))
        head.line(to: CGPoint(x: baseX - headHalf * sin(angle), y: baseY + headHalf * cos(angle)))
        head.close()
        sRGB.withAlphaComponent(alpha).setFill()
        head.fill()
    }

    // MARK: 命中测试（橡皮用）

    func hitTest(_ p: CGPoint, radius: CGFloat) -> Bool {
        let reach = radius + width * (pressures.isEmpty ? 0.5 : 0.62)
        switch tool {
        case .brush, .highlighter:
            for pt in points where hypot(pt.x - p.x, pt.y - p.y) <= reach { return true }
            return false

        case .line, .arrow:
            return Stroke.distance(from: p, toSegment: start, end) <= reach

        case .rect:
            let r = rectBetween()
            let outer = r.insetBy(dx: -reach, dy: -reach)
            let inner = r.insetBy(dx: reach, dy: reach)
            return outer.contains(p) && !(inner.width > 0 && inner.height > 0 && inner.contains(p))

        case .ellipse:
            let r = rectBetween()
            guard r.width > 1, r.height > 1 else { return false }
            let cx = r.midX, cy = r.midY
            let rx = r.width / 2, ry = r.height / 2
            let nx = (p.x - cx) / (rx + reach)
            let ny = (p.y - cy) / (ry + reach)
            let dist = sqrt(nx * nx + ny * ny)
            return abs(dist - 1) < 0.12 || dist < 0.85

        case .text:
            return bounds().insetBy(dx: -reach, dy: -reach).contains(p)

        case .eraser, .laser:
            return false
        }
    }

    static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let vx = b.x - a.x, vy = b.y - a.y
        let wx = p.x - a.x, wy = p.y - a.y
        let len2 = vx * vx + vy * vy
        if len2 < 0.0001 { return hypot(wx, wy) }
        var t = (wx * vx + wy * vy) / len2
        t = max(0, min(1, t))
        return hypot(p.x - (a.x + t * vx), p.y - (a.y + t * vy))
    }
}

// MARK: - 图层

struct Layer {
    var id = UUID()
    var name: String
    var strokes: [Stroke] = []
    var isVisible: Bool = true

    var count: Int { strokes.count }

    /// 图层索引对应的识别色（只用于面板上的小圆点）
    static func tagColor(_ index: Int) -> NSColor {
        let tags: [NSColor] = [
            NSColor(srgbRed: 0.95, green: 0.28, blue: 0.25, alpha: 1),
            NSColor(srgbRed: 0.99, green: 0.80, blue: 0.20, alpha: 1),
            NSColor(srgbRed: 0.24, green: 0.76, blue: 0.36, alpha: 1),
            NSColor(srgbRed: 0.16, green: 0.52, blue: 0.96, alpha: 1),
            NSColor(srgbRed: 0.55, green: 0.36, blue: 0.96, alpha: 1),
            NSColor(srgbRed: 0.10, green: 0.72, blue: 0.68, alpha: 1)
        ]
        return tags[index % tags.count]
    }
}

// MARK: - 全局状态

extension Notification.Name {
    static let inkStyleChanged = Notification.Name("inkStyleChanged")
    static let inkHistoryChanged = Notification.Name("inkHistoryChanged")
    static let inkLayersChanged = Notification.Name("inkLayersChanged")
}

final class InkEngine {
    static let shared = InkEngine()

    private let defaults = UserDefaults.standard

    var tool: Tool = .brush {
        didSet {
            defaults.set(tool.rawValue, forKey: "ink.tool")
            NotificationCenter.default.post(name: .inkStyleChanged, object: nil)
        }
    }

    var colorIndex: Int = 3 {
        didSet {
            defaults.set(colorIndex, forKey: "ink.colorIndex")
            NotificationCenter.default.post(name: .inkStyleChanged, object: nil)
        }
    }

    var sizeIndex: Int = 1 {
        didSet {
            defaults.set(sizeIndex, forKey: "ink.sizeIndex")
            NotificationCenter.default.post(name: .inkStyleChanged, object: nil)
        }
    }

    var color: NSColor {
        get { inkPalette[max(0, min(inkPalette.count - 1, colorIndex))] }
        set {
            if let idx = inkPalette.firstIndex(where: { $0.hexString == newValue.hexString }) {
                colorIndex = idx
            } else {
                inkPaletteOverride = newValue
                NotificationCenter.default.post(name: .inkStyleChanged, object: nil)
            }
        }
    }

    var inkPaletteOverride: NSColor?

    var currentWidth: CGFloat {
        switch tool {
        case .highlighter: return [14, 26, 42][clampedSize]
        case .eraser:      return [16, 28, 44][clampedSize]
        default:           return [2.5, 6, 13][clampedSize]
        }
    }

    var currentAlpha: CGFloat { tool == .highlighter ? 0.4 : 1.0 }

    var fontSize: CGFloat { [22, 30, 42][clampedSize] }

    /// 笔迹压感：默认自动（数位板读笔压，否则用运笔速度模拟）
    var pressureMode: PressureMode = .auto {
        didSet {
            defaults.set(pressureMode.rawValue, forKey: "ink.pressureMode")
            NotificationCenter.default.post(name: .inkStyleChanged, object: nil)
        }
    }

    /// 压感灵敏度：1.0 为标准，越小线宽越平，越大粗细反差越强
    var pressureSensitivity: CGFloat = 1.0 {
        didSet {
            defaults.set(Double(pressureSensitivity), forKey: "ink.pressureSensitivity")
        }
    }

    var usesPressure: Bool { pressureMode == .auto }

    private var clampedSize: Int { max(0, min(2, sizeIndex)) }

    func load() {
        if let raw = defaults.object(forKey: "ink.tool") as? Int, let t = Tool(rawValue: raw) { tool = t }
        if let c = defaults.object(forKey: "ink.colorIndex") as? Int { colorIndex = c }
        if let s = defaults.object(forKey: "ink.sizeIndex") as? Int { sizeIndex = s }
        if let pm = defaults.object(forKey: "ink.pressureMode") as? Int,
           let m = PressureMode(rawValue: pm) { pressureMode = m }
        if let ps = defaults.object(forKey: "ink.pressureSensitivity") as? Double {
            pressureSensitivity = CGFloat(min(max(ps, 0.2), 2.0))
        }
    }
}

extension NSColor {
    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "?" }
        return String(format: "%02X%02X%02X", Int(round(c.redComponent * 255)),
                      Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}
