import AppKit

protocol CanvasDelegate: AnyObject {
    func canvasDidRequestExit()
}

final class CanvasView: NSView {

    weak var delegate: CanvasDelegate?

    // MARK: - 图层

    private(set) var layers: [Layer] = [Layer(name: "图层 1")]
    private(set) var activeLayerIndex: Int = 0

    var activeLayer: Layer { layers[safe: activeLayerIndex] ?? layers[0] }

    /// 当前层的笔迹（读写都作用在当前层）
    var strokes: [Stroke] {
        get { layers[safe: activeLayerIndex]?.strokes ?? [] }
        set {
            guard layers.indices.contains(activeLayerIndex) else { return }
            layers[activeLayerIndex].strokes = newValue
        }
    }

    var canDeleteLayer: Bool { layers.count > 1 }

    var visibleStrokeCount: Int {
        layers.filter { $0.isVisible }.reduce(0) { $0 + $1.strokes.count }
    }

    // MARK: - 历史

    private struct Snapshot {
        var layers: [Layer]
        var active: Int
    }

    private var layerSerial = 1
    private var lastHintAt = Date.distantPast
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []

    /// 冻结模式下的背景截图
    var backgroundImage: NSImage? {
        didSet { backgroundCGImage = backgroundImage?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    }
    /// 冻结底图（快照合成用，避免拍到"实时画面"）
    private(set) var backgroundCGImage: CGImage?

    private var current: Stroke?
    private var pushedUndoForGesture = false
    private var sampler: PressureSampler?

    // 文字输入
    private var editor: NSTextField?

    // 橡皮
    private var eraserPoint: CGPoint?

    // 激光笔
    private var laserPoints: [(CGPoint, Date)] = []
    private var laserTimer: Timer?

    private let engine = InkEngine.shared

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { backgroundImage != nil }

    // MARK: - 生命周期

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
    }

    override func resetCursorRects() {
        let cursor: NSCursor = engine.tool == .text ? .iBeam : .crosshair
        addCursorRect(bounds, cursor: cursor)
    }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        if let bg = backgroundImage {
            bg.draw(in: bounds, from: .zero, operation: .copy, fraction: 1.0)
        } else {
            NSColor.clear.setFill()
            dirtyRect.fill()
        }

        NSGraphicsContext.saveGraphicsState()
        for layer in layers where layer.isVisible {
            for s in layer.strokes { s.draw() }
        }
        if let c = current, layers[safe: activeLayerIndex]?.isVisible == true {
            // 未落笔完的笔迹每帧都在变长：直接现算几何，不进缓存
            c.draw(cacheGeometry: false)
        }
        NSGraphicsContext.restoreGraphicsState()

        drawLaser()
        drawEraserRing()
    }

    private func drawLaser() {
        guard !laserPoints.isEmpty else { return }
        let now = Date()
        for (pt, t) in laserPoints {
            let age = now.timeIntervalSince(t)
            if age > 0.75 { continue }
            let alpha = max(0, 1 - age / 0.75)
            let r = max(3, engine.currentWidth * 0.55)
            let p = NSBezierPath(ovalIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
            NSColor(srgbRed: 1, green: 0.25, blue: 0.2, alpha: alpha * 0.85).setFill()
            p.fill()
            let inner = NSBezierPath(ovalIn: CGRect(x: pt.x - r * 0.45, y: pt.y - r * 0.45,
                                                   width: r * 0.9, height: r * 0.9))
            NSColor(white: 1, alpha: alpha * 0.9).setFill()
            inner.fill()
        }
    }

    private func drawEraserRing() {
        guard engine.tool == .eraser, let p = eraserPoint else { return }
        let r = engine.currentWidth * 0.5
        let ring = NSBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        NSColor.white.withAlphaComponent(0.9).setStroke()
        ring.lineWidth = 1.2
        ring.stroke()
        NSColor.black.withAlphaComponent(0.35).setStroke()
        let outer = NSBezierPath(ovalIn: CGRect(x: p.x - r - 1, y: p.y - r - 1,
                                                width: (r + 1) * 2, height: (r + 1) * 2))
        outer.lineWidth = 1
        outer.stroke()
    }

    // MARK: - 鼠标

    override func mouseDown(with event: NSEvent) {
        commitTextIfNeeded()
        window?.makeFirstResponder(self)

        let p = convert(event.locationInWindow, from: nil)
        pushedUndoForGesture = false
        sampler = nil

        switch engine.tool {
        case .text:
            beginTextEditing(at: p)
            return

        case .laser:
            laserPoints = [(p, Date())]
            startLaserTimer()
            needsDisplay = true
            return

        case .eraser:
            if strokes.isEmpty && visibleStrokeCount > 0 { showLayerHint() }
            pushUndo()
            pushedUndoForGesture = true
            erase(at: p)
            eraserPoint = p
            needsDisplay = true
            return

        default:
            var s = Stroke(tool: engine.tool, color: engine.color,
                           width: engine.currentWidth, start: p)
            s.alpha = engine.currentAlpha
            if engine.tool.isFreehand {
                s.points = [p]
                if engine.usesPressure {
                    let sp = PressureSampler(mode: engine.pressureMode,
                                             sensitivity: engine.pressureSensitivity)
                    sampler = sp
                    s.pressures = [sp.begin(at: p, event: event)]
                } else {
                    sampler = nil
                }
            }
            current = s
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)

        if engine.tool == .laser {
            laserPoints.append((p, Date()))
            if laserPoints.count > 400 { laserPoints.removeFirst(laserPoints.count - 400) }
            needsDisplay = true
            return
        }

        if engine.tool == .eraser {
            erase(at: p)
            eraserPoint = p
            needsDisplay = true
            return
        }

        guard var s = current else { return }
        if s.tool.isFreehand {
            if let last = s.points.last, hypot(p.x - last.x, p.y - last.y) < 0.6 { return }
            s.points.append(p)
            if !s.pressures.isEmpty, let sp = sampler {
                s.pressures.append(sp.next(at: p, event: event))
            }
        } else {
            s.end = constrained(s.start, p, event: event)
        }
        current = s
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)

        if engine.tool == .laser {
            laserPoints.append((p, Date()))
            return
        }

        if engine.tool == .eraser {
            eraserPoint = nil
            needsDisplay = true
            return
        }

        guard var s = current else { return }
        current = nil

        if s.tool.isFreehand {
            if s.points.count == 1 {
                s.points.append(CGPoint(x: s.points[0].x + 0.01, y: s.points[0].y))
                if !s.pressures.isEmpty { s.pressures.append(s.pressures[0]) }
            }
            if s.points.count < 2 { sampler = nil; needsDisplay = true; return }
            sampler?.finish(&s.pressures)
            sampler = nil
        } else {
            s.end = constrained(s.start, p, event: event)
            let d = hypot(s.end.x - s.start.x, s.end.y - s.start.y)
            if d < 2.5 { needsDisplay = true; return }
        }

        if !pushedUndoForGesture { pushUndo() }
        strokes.append(s)
        redoStack.removeAll()
        notifyHistory()
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        if engine.tool == .eraser {
            eraserPoint = convert(event.locationInWindow, from: nil)
            needsDisplay = true
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        delegate?.canvasDidRequestExit()
    }

    // MARK: - 约束

    private func constrained(_ a: CGPoint, _ b: CGPoint, event: NSEvent) -> CGPoint {
        let shift = event.modifierFlags.contains(.shift)
        switch engine.tool {
        case .line, .arrow:
            guard shift else { return b }
            return snapAngle(from: a, to: b)
        case .rect, .ellipse:
            guard shift else { return b }
            let w = b.x - a.x, h = b.y - a.y
            let m = max(abs(w), abs(h))
            return CGPoint(x: a.x + (w < 0 ? -m : m), y: a.y + (h < 0 ? -m : m))
        default:
            return b
        }
    }

    private func snapAngle(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 0 else { return b }
        let step = CGFloat.pi / 4
        let angle = (atan2(dy, dx) / step).rounded() * step
        return CGPoint(x: a.x + cos(angle) * len, y: a.y + sin(angle) * len)
    }

    // MARK: - 橡皮（只作用于当前层）

    private func erase(at p: CGPoint) {
        let r = engine.currentWidth * 0.5
        var result: [Stroke] = []
        result.reserveCapacity(strokes.count)

        for s in strokes {
            if s.tool.isFreehand {
                var run: [Int] = []
                var runs: [[Int]] = []
                let reach = r + s.width * (s.pressures.isEmpty ? 0.5 : 0.62)
                for (i, pt) in s.points.enumerated() {
                    if hypot(pt.x - p.x, pt.y - p.y) <= reach {
                        if run.count > 1 { runs.append(run) }
                        run = []
                    } else {
                        run.append(i)
                    }
                }
                if run.count > 1 { runs.append(run) }
                if runs.isEmpty { continue }

                // 一笔被切断成几段：几何缓存按笔迹 id 存，必须换新 id 并作废旧条目
                RibbonCache.shared.invalidate(s.id)
                for seg in runs {
                    var copy = s
                    copy.id = UUID()
                    copy.points = seg.map { s.points[$0] }
                    if !s.pressures.isEmpty {
                        copy.pressures = seg.map { s.pressures.indices.contains($0) ? s.pressures[$0] : 0.5 }
                    }
                    result.append(copy)
                }
            } else {
                if s.hitTest(p, radius: r) { continue }
                result.append(s)
            }
        }
        strokes = result
        notifyHistory()
    }

    /// 空层上用橡皮时提示一次（5 秒内不重复）
    private func showLayerHint() {
        guard Date().timeIntervalSince(lastHintAt) > 5 else { return }
        lastHintAt = Date()
        if let screen = window?.screen {
            Toast.show(text: "橡皮只擦当前层：请先在图层里选中要擦的那层", image: nil, on: screen)
        }
    }

    // MARK: - 文字

    private func beginTextEditing(at p: CGPoint) {
        let font = NSFont.systemFont(ofSize: engine.fontSize, weight: .semibold)
        let height = ceil(font.ascender - font.descender + 8)
        let field = NSTextField(frame: NSRect(x: p.x - 4, y: p.y - 4, width: 260, height: height))
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = font
        field.textColor = engine.color
        field.delegate = self
        field.target = self
        field.action = #selector(commitText)
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderString = "输入文字…"
        addSubview(field)
        editor = field
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKey()
        window?.makeFirstResponder(field)
    }

    @objc func commitText() {
        guard let field = editor else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty {
            pushUndo()
            var s = Stroke(tool: .text, color: engine.color, width: 1,
                           start: CGPoint(x: field.frame.minX + 4, y: field.frame.minY + 4))
            s.text = value
            s.fontSize = engine.fontSize
            strokes.append(s)
            redoStack.removeAll()
            notifyHistory()
        }
        field.removeFromSuperview()
        editor = nil
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    private func commitTextIfNeeded() {
        if editor != nil { commitText() }
    }

    // MARK: - 历史

    private func pushUndo() {
        undoStack.append(Snapshot(layers: layers, active: activeLayerIndex))
        if undoStack.count > 60 { undoStack.removeFirst(undoStack.count - 60) }
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isEmpty: Bool { layers.allSatisfy { $0.strokes.isEmpty } }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append(Snapshot(layers: layers, active: activeLayerIndex))
        layers = last.layers
        activeLayerIndex = min(max(0, last.active), layers.count - 1)
        notifyHistory()
        notifyLayers()
        needsDisplay = true
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(Snapshot(layers: layers, active: activeLayerIndex))
        layers = next.layers
        activeLayerIndex = min(max(0, next.active), layers.count - 1)
        notifyHistory()
        notifyLayers()
        needsDisplay = true
    }

    /// 真·清屏：所有图层一起清（可撤销）
    func clearAll() {
        guard !isEmpty else { return }
        pushUndo()
        for i in layers.indices { layers[i].strokes.removeAll() }
        redoStack.removeAll()
        notifyHistory()
        notifyLayers()
        needsDisplay = true
    }

    private func notifyHistory() {
        NotificationCenter.default.post(name: .inkHistoryChanged, object: self)
    }

    private func notifyLayers() {
        NotificationCenter.default.post(name: .inkLayersChanged, object: self)
    }

    // MARK: - 图层操作

    func addLayer(named customName: String? = nil) {
        pushUndo()
        layerSerial += 1
        let name = customName ?? "图层 \(layerSerial)"
        layers.append(Layer(name: name))
        activeLayerIndex = layers.count - 1
        redoStack.removeAll()
        notifyLayers()
        notifyHistory()
        needsDisplay = true
    }

    func deleteLayer(at index: Int) {
        guard layers.count > 1, layers.indices.contains(index) else { return }
        pushUndo()
        layers.remove(at: index)
        activeLayerIndex = max(0, min(activeLayerIndex, layers.count - 1))
        redoStack.removeAll()
        notifyLayers()
        notifyHistory()
        needsDisplay = true
    }

    func setLayerVisibility(at index: Int, visible: Bool) {
        guard layers.indices.contains(index) else { return }
        layers[index].isVisible = visible
        notifyLayers()
        needsDisplay = true
    }

    func selectLayer(_ index: Int) {
        guard layers.indices.contains(index) else { return }
        activeLayerIndex = index
        notifyLayers()
        needsDisplay = true
    }

    // MARK: - 多屏同步

    func exportLayers() -> (layers: [Layer], active: Int) {
        (layers, activeLayerIndex)
    }

    func restoreLayers(_ saved: [Layer], active: Int) {
        guard !saved.isEmpty else { return }
        layers = saved
        layerSerial = max(layerSerial, saved.count)
        activeLayerIndex = min(max(0, active), saved.count - 1)
        undoStack.removeAll()
        redoStack.removeAll()
        notifyHistory()
        notifyLayers()
        needsDisplay = true
    }

    // MARK: - 激光笔动画

    private func startLaserTimer() {
        laserTimer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            let now = Date()
            self.laserPoints.removeAll { now.timeIntervalSince($0.1) > 0.8 }
            if self.laserPoints.isEmpty && self.engine.tool != .laser {
                timer.invalidate()
                self.laserTimer = nil
            }
            self.needsDisplay = true
        }
        RunLoop.main.add(t, forMode: .common)
        laserTimer = t
    }

    func stopAnimations() {
        laserTimer?.invalidate()
        laserTimer = nil
        laserPoints.removeAll()
    }

    // MARK: - 键盘

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            if editor != nil {
                editor?.removeFromSuperview()
                editor = nil
                window?.makeFirstResponder(self)
                return
            }
            delegate?.canvasDidRequestExit()
            return
        }

        if let chars = event.charactersIgnoringModifiers?.lowercased() {
            if let n = Int(chars), n >= 1, n <= 9, let t = Tool(rawValue: n - 1) {
                engine.tool = t
                window?.invalidateCursorRects(for: self)
                needsDisplay = true
                return
            }
            if chars == "z" {
                if event.modifierFlags.contains(.shift) { redo() } else { undo() }
                return
            }
        }

        super.keyDown(with: event)
    }

    // MARK: - 调试样张

    /// 仅调试用：铺三层样张，检查各工具渲染与图层合成
    func loadDemo() {
        let baseY = bounds.midY

        var wave = Stroke(tool: .brush, color: inkPalette[3], width: 6,
                          start: CGPoint(x: 120, y: baseY + 120))
        wave.points = (0..<80).map { i in
            CGPoint(x: 120 + CGFloat(i) * 5.5,
                    y: baseY + 120 + sin(CGFloat(i) / 6.0) * 55)
        }
        // 样张带上压力起伏，一眼能看出压感是否生效
        wave.pressures = wave.points.indices.map { i in
            let t = CGFloat(i) / CGFloat(wave.points.count - 1)
            // 一次顺畅运笔：起笔轻、行笔重、收笔轻，叠一点细微的轻重变化
            let arc = sin(t * .pi)
            let ripple = 0.10 * sin(t * .pi * 5)
            return min(1, max(0.05, 0.20 + 0.72 * arc + ripple))
        }
        var hi = Stroke(tool: .highlighter, color: inkPalette[5], width: 26,
                        start: CGPoint(x: 140, y: baseY + 20))
        hi.alpha = 0.4
        hi.points = (0..<50).map { i in
            CGPoint(x: 140 + CGFloat(i) * 8, y: baseY + 20 + sin(CGFloat(i) / 9.0) * 6)
        }
        hi.pressures = hi.points.indices.map { i in
            let t = CGFloat(i) / CGFloat(hi.points.count - 1)
            return 0.45 + 0.5 * sin(t * .pi)
        }

        var arrow = Stroke(tool: .arrow, color: inkPalette[8], width: 6,
                           start: CGPoint(x: 150, y: baseY - 90))
        arrow.end = CGPoint(x: 420, y: baseY - 160)

        var rect = Stroke(tool: .rect, color: inkPalette[6], width: 5,
                          start: CGPoint(x: 470, y: baseY - 40))
        rect.end = CGPoint(x: 700, y: baseY - 200)

        var ellipse = Stroke(tool: .ellipse, color: inkPalette[9], width: 5,
                             start: CGPoint(x: 740, y: baseY - 40))
        ellipse.end = CGPoint(x: 900, y: baseY - 160)

        var text = Stroke(tool: .text, color: inkPalette[0], width: 1,
                          start: CGPoint(x: 150, y: baseY - 260))
        text.text = "幕笔 · 批注复刻版"
        text.fontSize = 36

        layers = [
            Layer(name: "标注", strokes: [wave, hi]),
            Layer(name: "图形", strokes: [arrow, rect, ellipse]),
            Layer(name: "文字", strokes: [text])
        ]
        layerSerial = 3
        activeLayerIndex = 1
        needsDisplay = true
        NotificationCenter.default.post(name: .inkLayersChanged, object: self)
    }
}

extension CanvasView: NSTextFieldDelegate {
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitText()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            editor?.removeFromSuperview()
            editor = nil
            window?.makeFirstResponder(self)
            return true
        }
        return false
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
