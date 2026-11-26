import AppKit


// MARK: - 图标

enum InkIcons {
    static func symbol(_ name: String, pointSize: CGFloat = 13) -> NSImage? {
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        return img.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium))
    }

    /// 文字工具用字母 A，避免系统把 textformat 符号本地化成「格式」字样
    static func letter(_ ch: String) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size)
        img.lockFocus()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let str = NSAttributedString(string: ch, attributes: attrs)
        let sz = str.size()
        str.draw(at: NSPoint(x: (size.width - sz.width) / 2, y: (size.height - sz.height) / 2 + 1))
        img.unlockFocus()
        img.isTemplate = true
        return img
    }

    /// 激光笔：同心圆点
    static func laser() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor.white.withAlphaComponent(0.30).setFill()
        NSBezierPath(ovalIn: NSRect(x: 2.5, y: 2.5, width: 13, height: 13)).fill()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: 6.5, y: 6.5, width: 5, height: 5)).fill()
        img.unlockFocus()
        img.isTemplate = true
        return img
    }
}

// MARK: - 按钮

final class InkButton: NSButton {
    var activeState = false { didSet { needsDisplay = true } }
    private var hovering = false

    init(image custom: NSImage?, tooltip: String, size: CGFloat = 30) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        self.isBordered = false
        self.bezelStyle = .regularSquare
        self.imagePosition = .imageOnly
        self.title = ""
        self.toolTip = tooltip
        self.contentTintColor = .white
        self.focusRingType = .none
        self.image = custom
        self.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size)
        ])
    }

    init(symbol: String, tooltip: String, size: CGFloat = 30) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        self.isBordered = false
        self.bezelStyle = .regularSquare
        self.imagePosition = .imageOnly
        self.title = ""
        self.toolTip = tooltip
        self.contentTintColor = .white
        self.focusRingType = .none
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip) {
            self.image = img.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        } else {
            self.title = String(tooltip.prefix(1))
            self.font = .systemFont(ofSize: 12)
        }
        self.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        if activeState {
            NSColor.white.withAlphaComponent(0.24).setFill()
            NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7).fill()
        } else if hovering {
            NSColor.white.withAlphaComponent(0.10).setFill()
            NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7).fill()
        }
        super.draw(dirtyRect)
    }
}

final class ColorButton: NSButton {
    var swatch: NSColor = .systemRed { didSet { needsDisplay = true } }
    private var hovering = false

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
        isBordered = false
        title = ""
        toolTip = "颜色"
        focusRingType = .none
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 30),
            heightAnchor.constraint(equalToConstant: 30)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        if hovering {
            NSColor.white.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7).fill()
        }
        let d: CGFloat = 17
        let rect = CGRect(x: (bounds.width - d) / 2, y: (bounds.height - d) / 2, width: d, height: d)
        NSColor.white.withAlphaComponent(0.85).setStroke()
        let ring = NSBezierPath(ovalIn: rect.insetBy(dx: -2.5, dy: -2.5))
        ring.lineWidth = 1.2
        ring.stroke()
        (swatch.usingColorSpace(.sRGB) ?? swatch).setFill()
        NSBezierPath(ovalIn: rect).fill()
    }
}

final class SwatchButton: NSButton {
    var swatch: NSColor = .black { didSet { needsDisplay = true } }
    var selectedState = false { didSet { needsDisplay = true } }

    init(color: NSColor) {
        super.init(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
        self.swatch = color
        isBordered = false
        title = ""
        focusRingType = .none
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 26),
            heightAnchor.constraint(equalToConstant: 26)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let d: CGFloat = 19
        let rect = CGRect(x: (bounds.width - d) / 2, y: (bounds.height - d) / 2, width: d, height: d)
        if selectedState {
            NSColor.white.setStroke()
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: -3, dy: -3))
            ring.lineWidth = 2
            ring.stroke()
        }
        (swatch.usingColorSpace(.sRGB) ?? swatch).setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSColor.black.withAlphaComponent(0.25).setStroke()
        let border = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
    }
}

final class WidthDotButton: NSButton {
    var level: Int = 0 { didSet { needsDisplay = true } }
    var selectedState = false { didSet { needsDisplay = true } }
    private var hovering = false

    init(level: Int) {
        super.init(frame: NSRect(x: 0, y: 0, width: 26, height: 30))
        self.level = level
        isBordered = false
        title = ""
        toolTip = ["细", "中", "粗"][level]
        focusRingType = .none
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 26),
            heightAnchor.constraint(equalToConstant: 30)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        if selectedState {
            NSColor.white.withAlphaComponent(0.32).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 3), xRadius: 6, yRadius: 6).fill()
        } else if hovering {
            NSColor.white.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 3), xRadius: 6, yRadius: 6).fill()
        }
        let d: CGFloat = [4, 7, 11][max(0, min(2, level))]
        let rect = CGRect(x: (bounds.width - d) / 2, y: (bounds.height - d) / 2, width: d, height: d)
        NSColor.white.withAlphaComponent(selectedState ? 1 : 0.75).setFill()
        NSBezierPath(ovalIn: rect).fill()
    }
}

// MARK: - 可拖动背景

final class ToolbarBackground: NSVisualEffectView {
    var onDrag: ((NSPoint) -> Void)?
    var onDragEnd: (() -> Void)?
    private var dragOrigin: NSPoint = .zero

    override func mouseDown(with event: NSEvent) {
        dragOrigin = window?.frame.origin ?? .zero
    }

    override func mouseDragged(with event: NSEvent) {
        guard let w = window, let screen = w.screen else { return }
        let dx = event.deltaX
        let dy = event.deltaY
        _ = dragOrigin
        var origin = w.frame.origin
        origin.x += dx
        origin.y -= dy
        let visible = screen.visibleFrame
        origin.x = min(max(origin.x, visible.minX - w.frame.width * 0.5), visible.maxX - w.frame.width * 0.5)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - 20)
        w.setFrameOrigin(origin)
        onDrag?(origin)
    }

    override func mouseUp(with event: NSEvent) {
        onDragEnd?()
    }
}

// MARK: - 工具栏

final class ToolbarController {

    let panel: NSPanel
    private let palettePanel: NSPanel
    private let stack = NSStackView()
    private var toolButtons: [Tool: InkButton] = [:]
    private var colorButton: ColorButton!
    private var widthButtons: [WidthDotButton] = []
    private var undoButton: InkButton!
    private var redoButton: InkButton!
    private var ghostButton: InkButton!
    private var freezeButton: InkButton!
    private var layerButton: InkButton!
    private var galleryButton: InkButton!
    private var paletteSwatches: [SwatchButton] = []
    private var paletteMonitor: Any?
    private var paletteVisible = false

    private let engine = InkEngine.shared

    var onTool: ((Tool) -> Void)?
    var onColor: ((NSColor) -> Void)?
    var onWidth: ((Int) -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onClear: (() -> Void)?
    var onFreeze: (() -> Void)?
    var onSnapshot: (() -> Void)?
    var onGallery: (() -> Void)?
    var onGhost: (() -> Void)?
    var onClose: (() -> Void)?

    // 图层
    var onAddLayer: (() -> Void)?
    var onDeleteLayer: ((Int) -> Void)?
    var onToggleLayer: ((Int, Bool) -> Void)?
    var onSelectLayer: ((Int) -> Void)?
    var canvasProvider: (() -> CanvasView?)?

    let layerPanel = LayerPanelController()

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 660, height: 50),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        palettePanel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 210, height: 80),
                               styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        configurePanel(panel, levelOffset: 1)
        configurePanel(palettePanel, levelOffset: 2)

        buildToolbar()
        buildPalette()

        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged),
                                               name: .inkStyleChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(historyChanged),
                                               name: .inkHistoryChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(layersChanged),
                                               name: .inkLayersChanged, object: nil)

        layerPanel.onAdd = { [weak self] in self?.onAddLayer?() }
        layerPanel.onDelete = { [weak self] idx in self?.onDeleteLayer?(idx) }
        layerPanel.onToggle = { [weak self] idx, vis in self?.onToggleLayer?(idx, vis) }
        layerPanel.onSelect = { [weak self] idx in self?.onSelectLayer?(idx) }

        restorePosition()
        refreshStyle()
    }

    private func configurePanel(_ p: NSPanel, levelOffset: Int) {
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + levelOffset)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isMovable = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.animationBehavior = .none
        p.hidesOnDeactivate = false
        p.ignoresMouseEvents = false
    }

    // MARK: 组装

    private func buildToolbar() {
        let bg = ToolbarBackground()
        bg.material = .hudWindow
        bg.blendingMode = .behindWindow
        bg.state = .active
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 14
        bg.layer?.masksToBounds = true
        bg.layer?.borderWidth = 1
        bg.layer?.borderColor = NSColor.white.withAlphaComponent(0.13).cgColor
        bg.onDrag = { [weak self] _ in self?.repositionFloatingPanels() }
        bg.onDragEnd = { [weak self] in self?.savePosition() }

        let tint = NSView()
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.42).cgColor
        tint.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(tint)
        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: bg.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            tint.topAnchor.constraint(equalTo: bg.topAnchor),
            tint.bottomAnchor.constraint(equalTo: bg.bottomAnchor)
        ])

        stack.orientation = .horizontal
        stack.spacing = 2
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false

        // 颜色
        colorButton = ColorButton()
        colorButton.target = self
        colorButton.action = #selector(togglePalette)
        stack.addArrangedSubview(colorButton)
        stack.addArrangedSubview(separator())

        // 工具
        for tool in Tool.allCases {
            let icon: NSImage?
            switch tool {
            case .text:  icon = InkIcons.letter("A")
            case .laser: icon = InkIcons.laser()
            default:     icon = InkIcons.symbol(tool.symbol) ?? InkIcons.letter(String(tool.title.prefix(1)))
            }
            let b = InkButton(image: icon, tooltip: "\(tool.title)  \(tool.rawValue + 1)")
            b.target = self
            b.action = #selector(toolClicked(_:))
            b.tag = tool.rawValue
            toolButtons[tool] = b
            stack.addArrangedSubview(b)
        }
        stack.addArrangedSubview(separator())

        // 粗细
        for i in 0..<3 {
            let b = WidthDotButton(level: i)
            b.target = self
            b.action = #selector(widthClicked(_:))
            b.tag = i
            widthButtons.append(b)
            stack.addArrangedSubview(b)
        }
        stack.addArrangedSubview(separator())

        // 动作
        undoButton = makeAction(symbol: "arrow.uturn.backward", tip: "撤销  ⌘Z", sel: #selector(undoClicked))
        redoButton = makeAction(symbol: "arrow.uturn.forward", tip: "重做  ⇧⌘Z", sel: #selector(redoClicked))
        _ = makeAction(symbol: "trash.fill", tip: "清屏  ⌘⌫", sel: #selector(clearClicked))
        layerButton = makeAction(symbol: "square.3.layers.3d", tip: "图层", sel: #selector(layersClicked))
        freezeButton = makeAction(symbol: "snowflake", tip: "冻结画面", sel: #selector(freezeClicked))
        _ = makeAction(symbol: "camera.fill", tip: "快照存板书库  ⌘S", sel: #selector(snapshotClicked))
        galleryButton = makeAction(symbol: "photo.on.rectangle.angled", tip: "板书库  ⌃⌥L",
                                   sel: #selector(galleryClicked))
        ghostButton = makeAction(symbol: "eye.slash", tip: "幽灵模式（鼠标穿透）", sel: #selector(ghostClicked))
        _ = makeAction(symbol: "xmark", tip: "退出批注  Esc", sel: #selector(closeClicked))

        bg.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: bg.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            stack.topAnchor.constraint(equalTo: bg.topAnchor),
            stack.bottomAnchor.constraint(equalTo: bg.bottomAnchor)
        ])

        panel.contentView = bg
        bg.layoutSubtreeIfNeeded()
        let size = stack.fittingSize
        panel.setContentSize(size)
        panel.contentView?.frame = NSRect(origin: .zero, size: size)
    }

    private func makeAction(symbol: String, tip: String, sel: Selector) -> InkButton {
        let b = InkButton(symbol: symbol, tooltip: tip)
        b.target = self
        b.action = sel
        stack.addArrangedSubview(b)
        return b
    }

    private func separator() -> NSView {
        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(line)
        NSLayoutConstraint.activate([
            holder.widthAnchor.constraint(equalToConstant: 9),
            holder.heightAnchor.constraint(equalToConstant: 22),
            line.widthAnchor.constraint(equalToConstant: 1),
            line.heightAnchor.constraint(equalToConstant: 18),
            line.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            line.centerYAnchor.constraint(equalTo: holder.centerYAnchor)
        ])
        return holder
    }

    private func buildPalette() {
        let bg = ToolbarBackground()
        bg.material = .hudWindow
        bg.blendingMode = .behindWindow
        bg.state = .active
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 12
        bg.layer?.masksToBounds = true
        bg.layer?.borderWidth = 1
        bg.layer?.borderColor = NSColor.white.withAlphaComponent(0.13).cgColor

        let tint = NSView()
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.42).cgColor
        tint.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(tint)
        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: bg.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            tint.topAnchor.constraint(equalTo: bg.topAnchor),
            tint.bottomAnchor.constraint(equalTo: bg.bottomAnchor)
        ])

        let grid = NSGridView()
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 4
        grid.columnSpacing = 4

        var rows: [[NSView]] = []
        for r in 0..<2 {
            var row: [NSView] = []
            for c in 0..<6 {
                let idx = r * 6 + c
                let b = SwatchButton(color: inkPalette[idx])
                b.target = self
                b.action = #selector(swatchClicked(_:))
                b.tag = idx
                paletteSwatches.append(b)
                row.append(b)
            }
            rows.append(row)
        }
        for row in rows { grid.addRow(with: row) }
        grid.rowAlignment = .none

        bg.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 10),
            grid.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -10),
            grid.topAnchor.constraint(equalTo: bg.topAnchor, constant: 10),
            grid.bottomAnchor.constraint(equalTo: bg.bottomAnchor, constant: -10)
        ])

        palettePanel.contentView = bg
        bg.layoutSubtreeIfNeeded()
        let size = grid.fittingSize
        palettePanel.setContentSize(NSSize(width: size.width + 20, height: size.height + 20))
        palettePanel.contentView?.frame = NSRect(origin: .zero, size: palettePanel.frame.size)
    }

    // MARK: 显示 / 隐藏

    func show(on screen: NSScreen) {
        ensureOnScreen(fallback: screen)
        panel.orderFrontRegardless()
    }

    /// 显示器变化后，记住的位置可能落在屏幕外
    private func ensureOnScreen(fallback: NSScreen) {
        let f = panel.frame
        let visible = NSScreen.screens.contains { $0.visibleFrame.intersects(f.insetBy(dx: 40, dy: 10)) }
        if !visible { placeDefault(on: fallback) }
    }

    func hide() {
        hidePalette()
        hideLayersPanel()
        panel.orderOut(nil)
    }

    /// 弹大面板（板书库）前先把小面板收起来
    func collapsePanels() {
        hidePalette()
        hideLayersPanel()
    }

    func setGalleryActive(_ on: Bool) {
        galleryButton?.activeState = on
    }

    func setGhostDimmed(_ ghost: Bool) {
        if ghost { hidePalette(); hideLayersPanel() }
        ghostButton?.activeState = ghost
        panel.alphaValue = ghost ? 0.35 : 1.0
        panel.ignoresMouseEvents = ghost
    }

    private func placeDefault(on screen: NSScreen) {
        let vf = screen.visibleFrame
        let size = panel.frame.size
        let origin = NSPoint(x: vf.midX - size.width / 2, y: vf.minY + 24)
        panel.setFrameOrigin(origin)
        savePosition()
    }

    private func restorePosition() {
        if let str = UserDefaults.standard.string(forKey: "ink.toolbarOrigin") {
            let parts = str.split(separator: ",").compactMap { Double($0) }
            if parts.count == 2 {
                panel.setFrameOrigin(NSPoint(x: parts[0], y: parts[1]))
            }
        }
    }

    private func savePosition() {
        let o = panel.frame.origin
        UserDefaults.standard.set("\(o.x),\(o.y)", forKey: "ink.toolbarOrigin")
    }

    // MARK: 展开调色板

    @objc private func togglePalette() {
        paletteVisible ? hidePalette() : showPalette()
    }

    private func positionPalette() {
        let size = palettePanel.frame.size
        let anchor = panel.frame
        var origin = NSPoint(x: anchor.minX, y: anchor.minY - size.height - 8)
        if let screen = panel.screen {
            if origin.y < screen.visibleFrame.minY + 4 { origin.y = anchor.maxY + 8 }
            origin.x = min(max(origin.x, screen.visibleFrame.minX + 4),
                           screen.visibleFrame.maxX - size.width - 4)
        }
        palettePanel.setFrameOrigin(origin)
    }

    private func showPalette() {
        hideLayersPanel()
        positionPalette()
        palettePanel.orderFrontRegardless()
        paletteVisible = true
        refreshStyle()

        paletteMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self = self, self.paletteVisible else { return event }
            let loc = NSEvent.mouseLocation
            if !self.palettePanel.frame.contains(loc) {
                self.hidePalette()
            }
            return event
        }
    }

    private func hidePalette() {
        paletteVisible = false
        palettePanel.orderOut(nil)
        if let m = paletteMonitor { NSEvent.removeMonitor(m); paletteMonitor = nil }
    }

    // MARK: 状态刷新

    @objc private func styleChanged(_ note: Notification) { refreshStyle() }

    @objc private func historyChanged(_ note: Notification) { refreshHistory() }

    func refreshStyle() {
        for (tool, b) in toolButtons { b.activeState = (tool == engine.tool) }
        colorButton.swatch = engine.color
        for (i, b) in widthButtons.enumerated() { b.selectedState = (i == engine.sizeIndex) }
        for (i, s) in paletteSwatches.enumerated() { s.selectedState = (i == engine.colorIndex) }
        ghostButton.activeState = false
        for b in toolButtons.values { b.needsDisplay = true }
        for b in widthButtons { b.needsDisplay = true }
        for s in paletteSwatches { s.needsDisplay = true }
    }

    func refreshHistory() {
        undoButton.isEnabled = true
        redoButton.isEnabled = true
    }

    func setFreezeActive(_ on: Bool) {
        freezeButton?.activeState = on
    }

    // MARK: 动作

    @objc private func toolClicked(_ sender: NSButton) {
        guard let t = Tool(rawValue: sender.tag) else { return }
        onTool?(t)
    }

    @objc private func widthClicked(_ sender: NSButton) {
        onWidth?(sender.tag)
    }

    @objc private func swatchClicked(_ sender: NSButton) {
        let c = inkPalette[sender.tag]
        onColor?(c)
        hidePalette()
    }

    @objc private func layersClicked() {
        if layerPanel.isVisible {
            hideLayersPanel()
            return
        }
        hidePalette()
        layerPanel.canvas = canvasProvider?()
        layerPanel.show(above: panel.frame, on: panel.screen)
        layerButton.activeState = true
    }

    private func hideLayersPanel() {
        layerPanel.hide()
        layerButton?.activeState = false
    }

    private func repositionFloatingPanels() {
        if paletteVisible { positionPalette() }
        if layerPanel.isVisible { layerPanel.position(above: panel.frame, on: panel.screen) }
    }

    @objc private func layersChanged(_ note: Notification) {
        layerButton?.activeState = layerPanel.isVisible
        guard layerPanel.isVisible else { return }
        let current = canvasProvider?()
        if let source = note.object as? CanvasView, let current = current, source !== current { return }
        layerPanel.canvas = current
        // 延后一帧再重建，避免在按钮自身的 action 里把按钮销毁
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.layerPanel.isVisible else { return }
            self.layerPanel.reload()
            self.layerPanel.position(above: self.panel.frame, on: self.panel.screen)
        }
    }

    @objc private func undoClicked() { onUndo?() }
    @objc private func redoClicked() { onRedo?() }
    @objc private func clearClicked() { onClear?() }
    @objc private func freezeClicked() { onFreeze?() }
    @objc private func snapshotClicked() { onSnapshot?() }
    @objc private func galleryClicked() { onGallery?() }
    @objc private func ghostClicked() { onGhost?() }
    @objc private func closeClicked() { onClose?() }
}
