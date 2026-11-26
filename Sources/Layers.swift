import AppKit

// MARK: - HUD 底板

enum HudPanel {
    static func make(cornerRadius: CGFloat = 12) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        // 强制深色外观：浮层会盖在任意浅色内容上，白字与黑底不能跟着系统外观走
        v.appearance = NSAppearance(named: .darkAqua)
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = cornerRadius
        v.layer?.masksToBounds = true
        v.layer?.borderWidth = 1
        v.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor

        let tint = NSView()
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.42).cgColor
        tint.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(tint)
        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            tint.topAnchor.constraint(equalTo: v.topAnchor),
            tint.bottomAnchor.constraint(equalTo: v.bottomAnchor)
        ])
        return v
    }
}

// MARK: - 小按钮

final class SmallButton: NSButton {
    private var fill: NSColor
    private var hovered = false

    init(title: String, fill: NSColor = NSColor.white.withAlphaComponent(0.12), fontSize: CGFloat = 11.5) {
        self.fill = fill
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        self.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
            .foregroundColor: NSColor.white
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

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        var color = fill
        if hovered { color = color.blended(withFraction: 0.18, of: .white) ?? color }
        if !isEnabled { color = NSColor.white.withAlphaComponent(0.06) }
        color.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        super.draw(dirtyRect)
    }
}

// MARK: - 图层行

final class LayerRowView: NSView {
    let layerIndex: Int
    var layerName: String = ""
    var count: Int = 0
    var isActive: Bool = false
    var isVisible: Bool = true {
        didSet { eyeButton.image = eyeImage() }
    }
    private let eyeButton = NSButton()
    var onSelect: (() -> Void)?
    var onToggle: (() -> Void)?

    init(index: Int) {
        self.layerIndex = index
        super.init(frame: .zero)
        wantsLayer = false

        eyeButton.isBordered = false
        eyeButton.bezelStyle = .regularSquare
        eyeButton.title = ""
        eyeButton.focusRingType = .none
        eyeButton.contentTintColor = .white
        eyeButton.target = self
        eyeButton.action = #selector(toggle)
        eyeButton.toolTip = "显示 / 隐藏该图层"
        eyeButton.frame = NSRect(x: 4, y: 6, width: 22, height: 22)
        addSubview(eyeButton)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func eyeImage() -> NSImage? {
        let name = isVisible ? "eye" : "eye.slash"
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
    }

    func refresh() {
        eyeButton.image = eyeImage()
        eyeButton.contentTintColor = NSColor.white.withAlphaComponent(isVisible ? 0.9 : 0.4)
        needsDisplay = true
    }

    @objc private func toggle() { onToggle?() }

    override func mouseDown(with event: NSEvent) {
        onSelect?()
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0, dy: 1)
        if isActive {
            NSColor.white.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
            // 左侧识别色条
            let bar = NSRect(x: 0.5, y: r.minY + 5, width: 3, height: r.height - 10)
            Layer.tagColor(layerIndex).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        }

        let alpha: CGFloat = isVisible ? 1.0 : 0.4

        // 名字
        let nameAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: isActive ? .semibold : .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(alpha)
        ]
        let nameRect = NSRect(x: 32, y: 8, width: bounds.width - 90, height: 16)
        (layerName as NSString).draw(in: nameRect, withAttributes: nameAttrs)

        // 笔数
        let countAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.45 * alpha)
        ]
        let countStr = "\(count) 笔" as NSString
        let size = countStr.size(withAttributes: countAttrs)
        countStr.draw(at: NSPoint(x: bounds.width - size.width - 10, y: 9), withAttributes: countAttrs)
    }
}

// MARK: - 图层面板

final class LayerPanelController {

    let panel: NSPanel
    private let content = HudPanel.make()
    private let body = NSView()
    weak var canvas: CanvasView?

    var onAdd: (() -> Void)?
    var onDelete: ((Int) -> Void)?
    var onToggle: ((Int, Bool) -> Void)?
    var onSelect: ((Int) -> Void)?

    private let width: CGFloat = 246
    private let rowHeight: CGFloat = 32
    private var outsideMonitor: Any?
    private(set) var isVisible = false

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: 140),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 2)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.contentView = content

        body.autoresizingMask = [.width, .height]
        body.frame = content.bounds
        content.addSubview(body)
    }

    // MARK: 刷新

    func reload() {
        body.subviews.forEach { $0.removeFromSuperview() }

        guard let canvas = canvas else { return }
        let layers = canvas.layers
        let n = max(1, layers.count)
        let height = 70 + CGFloat(n) * rowHeight
        panel.setContentSize(NSSize(width: width, height: height))
        content.frame = NSRect(x: 0, y: 0, width: width, height: height)
        body.frame = NSRect(x: 0, y: 0, width: width, height: height)

        // 标题
        let title = NSTextField(labelWithString: "图层")
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = NSColor.white.withAlphaComponent(0.85)
        title.frame = NSRect(x: 10, y: height - 26, width: 80, height: 16)
        body.addSubview(title)

        let hint = NSTextField(labelWithString: "共 \(layers.count) 层")
        hint.font = .systemFont(ofSize: 10.5)
        hint.textColor = NSColor.white.withAlphaComponent(0.42)
        hint.alignment = .right
        hint.frame = NSRect(x: width - 90, y: height - 25, width: 80, height: 14)
        body.addSubview(hint)

        // 图层行（顶层在上）
        for displayIndex in 0..<layers.count {
            let layerIndex = layers.count - 1 - displayIndex
            let layer = layers[layerIndex]
            let row = LayerRowView(index: layerIndex)
            // displayIndex 0 = 顶层，画在最上面
            row.frame = NSRect(x: 4, y: 40 + CGFloat(layers.count - 1 - displayIndex) * rowHeight,
                               width: width - 8, height: rowHeight)
            row.layerName = layer.name
            row.count = layer.count
            row.isActive = (layerIndex == canvas.activeLayerIndex)
            row.isVisible = layer.isVisible
            row.refresh()
            row.onSelect = { [weak self] in self?.onSelect?(layerIndex) }
            row.onToggle = { [weak self] in
                self?.onToggle?(layerIndex, !layer.isVisible)
            }
            body.addSubview(row)
        }

        // 底部按钮
        let addBtn = SmallButton(title: "＋ 新建图层",
                                 fill: NSColor(srgbRed: 0.16, green: 0.52, blue: 0.96, alpha: 0.85))
        addBtn.frame = NSRect(x: 8, y: 8, width: width - 92, height: 26)
        addBtn.target = self
        addBtn.action = #selector(addTapped)
        body.addSubview(addBtn)

        let delBtn = SmallButton(title: "删除")
        delBtn.frame = NSRect(x: width - 78, y: 8, width: 70, height: 26)
        delBtn.target = self
        delBtn.action = #selector(deleteTapped)
        delBtn.isEnabled = canvas.canDeleteLayer
        body.addSubview(delBtn)

        if isVisible { panel.orderFrontRegardless() }
    }

    @objc private func addTapped() { onAdd?() }

    @objc private func deleteTapped() {
        guard let canvas = canvas else { return }
        onDelete?(canvas.activeLayerIndex)
    }

    // MARK: 显示

    func show(above anchor: NSRect, on screen: NSScreen?) {
        reload()
        position(above: anchor, on: screen)
        panel.orderFrontRegardless()
        isVisible = true

        outsideMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self = self, self.isVisible else { return event }
            if !self.panel.frame.contains(NSEvent.mouseLocation) {
                self.hide()
            }
            return event
        }
    }

    func position(above anchor: NSRect, on screen: NSScreen?) {
        let h = panel.frame.height
        var origin = NSPoint(x: anchor.minX, y: anchor.maxY + 8)
        if let s = screen ?? panel.screen {
            let vf = s.visibleFrame
            if origin.y + h > vf.maxY - 4 { origin.y = anchor.minY - h - 8 }
            origin.x = min(max(origin.x, vf.minX + 4), vf.maxX - width - 4)
            origin.y = max(origin.y, vf.minY + 4)
        }
        panel.setFrameOrigin(origin)
    }

    func hide() {
        isVisible = false
        panel.orderOut(nil)
        if let m = outsideMonitor { NSEvent.removeMonitor(m); outsideMonitor = nil }
    }
}
