import AppKit
import UniformTypeIdentifiers

// MARK: - 工具

private func aspectFit(_ src: NSSize, in rect: NSRect) -> NSRect {
    guard src.width > 0, src.height > 0 else { return rect }
    let scale = min(rect.width / src.width, rect.height / src.height)
    let w = src.width * scale
    let h = src.height * scale
    return NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - 一张缩略图

final class ShotTile: NSView {

    let shot: Shot
    let sequence: Int
    var thumb: NSImage?

    var selected = false { didSet { needsDisplay = true } }
    private var hovered = false

    var onSelect: (() -> Void)?
    var onOpen: (() -> Void)?
    var onCopy: (() -> Void)?
    var onExport: (() -> Void)?
    var onDelete: (() -> Void)?
    var onReveal: (() -> Void)?

    init(shot: Shot, sequence: Int) {
        self.shot = shot
        self.sequence = sequence
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 { onOpen?() } else { onSelect?() }
    }

    // 右键菜单：复制 / 导出 / 在访达中显示 / 删除
    override func menu(for event: NSEvent) -> NSMenu? {
        onSelect?()
        let m = NSMenu()
        func item(_ title: String, _ sel: Selector) {
            let it = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            it.target = self
            m.addItem(it)
        }
        item("复制到剪贴板", #selector(ctxCopy))
        item("导出这张…", #selector(ctxExport))
        item("在访达中显示", #selector(ctxReveal))
        m.addItem(.separator())
        item("删除这张板书", #selector(ctxDelete))
        return m
    }

    @objc private func ctxCopy() { onCopy?() }
    @objc private func ctxExport() { onExport?() }
    @objc private func ctxReveal() { onReveal?() }
    @objc private func ctxDelete() { onDelete?() }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75),
                                xRadius: 9, yRadius: 9)
        if selected {
            NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
        } else if hovered {
            NSColor.white.withAlphaComponent(0.10).setFill()
        } else {
            NSColor.white.withAlphaComponent(0.055).setFill()
        }
        card.fill()
        if selected {
            NSColor.controlAccentColor.setStroke()
            card.lineWidth = 1.6
            card.stroke()
        }

        // 缩略图
        let imgRect = NSRect(x: 6, y: 6, width: bounds.width - 12, height: bounds.height - 36)
        guard imgRect.width > 2, imgRect.height > 2 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: imgRect, xRadius: 6, yRadius: 6).addClip()
        NSColor.black.withAlphaComponent(0.55).setFill()
        imgRect.fill()
        if let img = thumb {
            img.draw(in: aspectFit(img.size, in: imgRect), from: .zero,
                     operation: .sourceOver, fraction: 1)
        } else {
            let hint = "…" as NSString
            hint.draw(at: NSPoint(x: imgRect.midX - 4, y: imgRect.midY - 8), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.white.withAlphaComponent(0.5)
            ])
        }
        NSGraphicsContext.restoreGraphicsState()

        // 时间 + 序号
        let baseY = bounds.height - 24
        (shot.timeText as NSString).draw(at: NSPoint(x: 8, y: baseY), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.82)
        ])

        let badge = "#\(sequence)" as NSString
        let badgeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.38)
        ]
        let badgeSize = badge.size(withAttributes: badgeAttrs)
        badge.draw(at: NSPoint(x: bounds.width - badgeSize.width - 8, y: baseY + 1),
                   withAttributes: badgeAttrs)
    }
}

// MARK: - 板书库面板

final class GalleryController: NSObject {

    let panel: NSPanel

    private let content = HudPanel.make(cornerRadius: 16)
    private let lib = ShotLibrary.shared

    private var scroll: NSScrollView!
    private var doc = FlippedView()

    private var titleLabel: NSTextField!
    private var subLabel: NSTextField!
    private var exportAllBtn: SmallButton!
    private var folderBtn: NSButton!
    private var closeBtn: NSButton!

    private var footerHint: NSTextField!
    private var copyBtn: SmallButton!
    private var exportBtn: SmallButton!
    private var deleteBtn: SmallButton!

    private var previewBox: NSView!
    private var previewImage: NSImageView!

    private var selectedID: UUID?
    private var previewID: UUID?

    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private(set) var isVisible = false

    /// 弹系统对话框前要收起浮层（浮层层级比对话框高），结束后恢复
    var onBeforeModal: (() -> Void)?
    var onAfterModal: (() -> Void)?
    /// 在访达中显示（AppDelegate 会先退出批注，否则浮层盖住 Finder）
    var onReveal: ((URL) -> Void)?
    /// 需要提示时（Toast 在 AppDelegate 里发）
    var onToast: ((String) -> Void)?
    /// 面板收起（点外部 / Esc），用来同步工具栏按钮状态
    var onHide: (() -> Void)?
    /// 这些位置不算"点外面"（工具栏上的板书库按钮就在外面，否则会先收起再被按钮打开）
    var shouldIgnoreOutsideClick: ((NSPoint) -> Bool)?

    private let W: CGFloat = 780
    private let H: CGFloat = 566
    private let footerH: CGFloat = 50
    private let headerH: CGFloat = 58

    override init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: W, height: H),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        super.init()

        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 4)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = content

        buildChrome()

        NotificationCenter.default.addObserver(self, selector: #selector(shotsChanged),
                                               name: ShotLibrary.didChange, object: nil)
    }

    @objc private func shotsChanged() {
        guard isVisible else { return }
        reload()
    }

    // MARK: - 组装框架

    private func buildChrome() {
        titleLabel = NSTextField(labelWithString: "板书库")
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = NSColor.white.withAlphaComponent(0.92)
        titleLabel.frame = NSRect(x: 20, y: H - 36, width: 320, height: 20)
        content.addSubview(titleLabel)

        subLabel = NSTextField(labelWithString: "")
        subLabel.font = .systemFont(ofSize: 10.5)
        subLabel.textColor = NSColor.white.withAlphaComponent(0.42)
        subLabel.frame = NSRect(x: 20, y: H - 52, width: 420, height: 14)
        content.addSubview(subLabel)

        closeBtn = makeIconButton(symbol: "xmark", tooltip: "关闭  Esc",
                                  frame: NSRect(x: W - 40, y: H - 40, width: 26, height: 26))
        closeBtn.target = self
        closeBtn.action = #selector(closeTapped)
        content.addSubview(closeBtn)

        folderBtn = makeIconButton(symbol: "folder", tooltip: "在访达中打开板书库",
                                   frame: NSRect(x: W - 72, y: H - 40, width: 26, height: 26))
        folderBtn.target = self
        folderBtn.action = #selector(folderTapped)
        content.addSubview(folderBtn)

        exportAllBtn = SmallButton(title: "全部导出 PDF",
                                   fill: NSColor(srgbRed: 0.16, green: 0.52, blue: 0.96, alpha: 0.8),
                                   fontSize: 11)
        exportAllBtn.frame = NSRect(x: W - 72 - 8 - 104, y: H - 41, width: 104, height: 28)
        exportAllBtn.target = self
        exportAllBtn.action = #selector(exportAllTapped)
        content.addSubview(exportAllBtn)

        let headerLine = NSView(frame: NSRect(x: 0, y: H - headerH, width: W, height: 1))
        headerLine.wantsLayer = true
        headerLine.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
        content.addSubview(headerLine)

        // 滚动区
        scroll = NSScrollView(frame: NSRect(x: 0, y: footerH, width: W, height: H - headerH - footerH))
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.documentView = doc
        content.addSubview(scroll)

        // 大图预览（盖在滚动区上）
        let pv = NSView(frame: scroll.frame)
        pv.wantsLayer = true
        pv.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        pv.layer?.cornerRadius = 12
        pv.layer?.masksToBounds = true
        pv.isHidden = true

        previewImage = NSImageView(frame: pv.bounds.insetBy(dx: 12, dy: 12))
        previewImage.imageScaling = .scaleProportionallyDown
        previewImage.autoresizingMask = [.width, .height]
        previewImage.wantsLayer = true
        pv.addSubview(previewImage)

        content.addSubview(pv)
        previewBox = pv

        // 底栏
        let footerLine = NSView(frame: NSRect(x: 0, y: footerH - 1, width: W, height: 1))
        footerLine.wantsLayer = true
        footerLine.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
        content.addSubview(footerLine)

        footerHint = NSTextField(labelWithString: "单击选中 · 双击看大图 · 右键更多")
        footerHint.font = .systemFont(ofSize: 10.5)
        footerHint.textColor = NSColor.white.withAlphaComponent(0.40)
        footerHint.frame = NSRect(x: 20, y: 18, width: 420, height: 14)
        content.addSubview(footerHint)

        deleteBtn = SmallButton(title: "删除")
        deleteBtn.frame = NSRect(x: W - 16 - 76, y: 12, width: 76, height: 26)
        deleteBtn.target = self
        deleteBtn.action = #selector(deleteTapped)
        content.addSubview(deleteBtn)

        exportBtn = SmallButton(title: "导出…")
        exportBtn.frame = NSRect(x: W - 16 - 76 - 8 - 76, y: 12, width: 76, height: 26)
        exportBtn.target = self
        exportBtn.action = #selector(exportTapped)
        content.addSubview(exportBtn)

        copyBtn = SmallButton(title: "复制")
        copyBtn.frame = NSRect(x: W - 16 - 76 - 8 - 76 - 8 - 76, y: 12, width: 76, height: 26)
        copyBtn.target = self
        copyBtn.action = #selector(copyTapped)
        content.addSubview(copyBtn)
    }

    private func makeIconButton(symbol: String, tooltip: String, frame: NSRect) -> NSButton {
        let b = NSButton(frame: frame)
        b.isBordered = false
        b.bezelStyle = .regularSquare
        b.title = ""
        b.imagePosition = .imageOnly
        b.contentTintColor = NSColor.white.withAlphaComponent(0.75)
        b.focusRingType = .none
        b.toolTip = tooltip
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
        return b
    }

    // MARK: - 刷新

    func reload() {
        lib.ensureLoaded()

        let previewing = previewID.flatMap { id in lib.shots.first { $0.id == id } }

        if let shot = previewing {
            titleLabel.stringValue = "第 \(lib.sequence(of: shot)) 张"
            subLabel.stringValue = "\(shot.fullText) · \(shot.pixelSizeText) px · ← → 切换 · Esc 返回"
            previewBox.isHidden = false
            scroll.isHidden = true
            previewImage.image = lib.image(for: shot)
            footerHint.stringValue = "← → 切换 · 空格 / Esc 返回列表"
            titleLabel.frame.size.width = 420
        } else {
            previewID = nil
            titleLabel.stringValue = "板书库"
            subLabel.stringValue = lib.count == 0
                ? "还没有板书"
                : "\(lib.count) 张 · \(lib.sizeText) · 按日期分组"
            previewBox.isHidden = true
            scroll.isHidden = false
            footerHint.stringValue = "单击选中 · 双击看大图 · 右键更多"
            rebuildGrid()
        }

        exportAllBtn.isEnabled = lib.count > 0
        let current = currentShot
        copyBtn.isEnabled = current != nil
        exportBtn.isEnabled = current != nil
        deleteBtn.isEnabled = current != nil

        if isVisible { panel.orderFrontRegardless() }
    }

    /// 当前操作对象：预览中的 → 选中的
    private var currentShot: Shot? {
        if let id = previewID, let s = lib.shots.first(where: { $0.id == id }) { return s }
        if let id = selectedID, let s = lib.shots.first(where: { $0.id == id }) { return s }
        return nil
    }

    private func rebuildGrid() {
        doc.subviews.forEach { $0.removeFromSuperview() }

        guard lib.count > 0 else {
            let icon = NSImageView(frame: NSRect(x: W / 2 - 26, y: (scroll.frame.height) / 2 - 10,
                                                 width: 52, height: 52))
            icon.image = NSImage(systemSymbolName: "photo.on.rectangle.angled",
                                 accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 40, weight: .light))
            icon.contentTintColor = NSColor.white.withAlphaComponent(0.22)
            doc.addSubview(icon)

            let label = NSTextField(labelWithString: "批注时按 ⌃⌥S 拍一张，板书就会存到这里")
            label.font = .systemFont(ofSize: 12)
            label.textColor = NSColor.white.withAlphaComponent(0.38)
            label.alignment = .center
            label.frame = NSRect(x: 0, y: scroll.frame.height / 2 + 52, width: W, height: 18)
            doc.addSubview(label)

            doc.frame = NSRect(x: 0, y: 0, width: W, height: scroll.frame.height)
            return
        }

        let cols = 3
        let gap: CGFloat = 12
        let inset: CGFloat = 16
        let tileW = floor((W - inset * 2 - gap * CGFloat(cols - 1)) / CGFloat(cols))
        let thumbH = floor(tileW * 0.62)
        let tileH = thumbH + 30
        let retina: CGFloat = 2

        var y: CGFloat = inset
        var lastDay = ""
        var col = 0

        for shot in lib.shots {
            if shot.dayKey != lastDay {
                if col != 0 { y += tileH + gap; col = 0 }
                let header = NSTextField(labelWithString: shot.dayTitle)
                header.font = .systemFont(ofSize: 11.5, weight: .semibold)
                header.textColor = NSColor.white.withAlphaComponent(0.55)
                header.frame = NSRect(x: inset + 2, y: y, width: 260, height: 15)
                doc.addSubview(header)
                y += 22
                lastDay = shot.dayKey
            }

            let x = inset + CGFloat(col) * (tileW + gap)
            let tile = ShotTile(shot: shot, sequence: lib.sequence(of: shot))
            tile.frame = NSRect(x: x, y: y, width: tileW, height: tileH)
            tile.thumb = lib.thumbnail(for: shot, maxPixel: tileW * retina)
            tile.selected = (shot.id == selectedID)
            tile.onSelect = { [weak self] in self?.select(shot.id) }
            tile.onOpen = { [weak self] in self?.openPreview(shot.id) }
            tile.onCopy = { [weak self] in self?.select(shot.id); self?.copyTapped() }
            tile.onExport = { [weak self] in self?.select(shot.id); self?.exportTapped() }
            tile.onDelete = { [weak self] in self?.select(shot.id); self?.deleteTapped() }
            tile.onReveal = { [weak self] in self?.reveal(shot) }
            doc.addSubview(tile)

            col += 1
            if col == cols { col = 0; y += tileH + gap }
        }

        let totalH = (col == 0 ? y - gap : y + tileH) + inset
        doc.frame = NSRect(x: 0, y: 0, width: W, height: max(totalH, scroll.frame.height))
    }

    private func select(_ id: UUID) {
        selectedID = id
        doc.subviews.compactMap { $0 as? ShotTile }.forEach { $0.selected = ($0.shot.id == id) }
        let current = currentShot
        copyBtn.isEnabled = current != nil
        exportBtn.isEnabled = current != nil
        deleteBtn.isEnabled = current != nil
    }

    func openPreview(_ id: UUID) {
        previewID = id
        selectedID = id
        reload()
    }

    private func closePreview() {
        previewID = nil
        reload()
    }

    // MARK: - 显示 / 隐藏

    func show(on screen: NSScreen?) {
        lib.ensureLoaded()
        // 上次选中的那张可能已被删掉
        if let id = selectedID, lib.shots.contains(where: { $0.id == id }) {
            // 保留
        } else {
            selectedID = lib.shots.first?.id
        }
        reload()
        position(on: screen ?? NSScreen.main)
        panel.orderFrontRegardless()
        isVisible = true
        installMonitors()
    }

    private func position(on screen: NSScreen?) {
        guard let vf = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let origin = NSPoint(x: vf.midX - W / 2, y: vf.midY - H / 2 + 30)
        panel.setFrameOrigin(origin)
    }

    func hide() {
        isVisible = false
        previewID = nil
        panel.orderOut(nil)
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        if let m = clickMonitor { NSEvent.removeMonitor(m); clickMonitor = nil }
        onHide?()
    }

    private func installMonitors() {
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self = self, self.isVisible else { return event }
                return self.handleKey(event) ? nil : event
            }
        }
        if clickMonitor == nil {
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
                guard let self = self, self.isVisible else { return event }
                let loc = NSEvent.mouseLocation
                if self.panel.frame.contains(loc) { return event }
                if self.shouldIgnoreOutsideClick?(loc) == true { return event }
                // 点面板外：收起（事件继续传下去，不挡批注）
                self.hide()
                return event
            }
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53:  // Esc
            if previewID != nil { closePreview() } else { hide() }
            return true
        case 51, 117:  // Delete / ForwardDelete
            if currentShot != nil, previewID == nil { deleteTapped(); return true }
            return false
        case 49:  // Space
            guard let s = currentShot else { return false }
            if previewID == nil { openPreview(s.id) } else { closePreview() }
            return true
        case 123, 124:  // ← →
            if previewID != nil {
                stepPreview(forward: event.keyCode == 124)
            } else {
                moveSelection(forward: event.keyCode == 124)
            }
            return true
        default:
            break
        }

        // ⌘C
        if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "c" {
            if currentShot != nil { copyTapped(); return true }
        }
        return false
    }

    /// shots 是新→旧：序号越大越早，所以「→ 下一张」＝索引 -1
    private func stepPreview(forward: Bool) {
        guard let id = previewID ?? selectedID,
              let idx = lib.shots.firstIndex(where: { $0.id == id }) else { return }
        let target = forward ? idx - 1 : idx + 1
        guard lib.shots.indices.contains(target) else { return }
        openPreview(lib.shots[target].id)
    }

    /// 列表里用方向键挪选中项，不打开大图
    private func moveSelection(forward: Bool) {
        guard let id = selectedID,
              let idx = lib.shots.firstIndex(where: { $0.id == id }) else { return }
        let target = forward ? idx - 1 : idx + 1
        guard lib.shots.indices.contains(target) else { return }
        let next = lib.shots[target].id
        select(next)
        if let tile = doc.subviews.compactMap({ $0 as? ShotTile }).first(where: { $0.shot.id == next }) {
            scroll.contentView.scrollToVisible(tile.frame.insetBy(dx: 0, dy: -8))
        }
    }

    // MARK: - 动作

    @objc private func closeTapped() { hide() }

    @objc private func folderTapped() {
        let dir = lib.directory
        hide()
        onReveal?(dir)
    }

    @objc private func copyTapped() {
        guard let shot = currentShot, let img = lib.image(for: shot),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        Snapshotter.copyToPasteboard(cg)
        onToast?("已复制第 \(lib.sequence(of: shot)) 张板书")
    }

    @objc private func exportTapped() {
        guard let shot = currentShot else { return }
        savePanel(shots: [shot], fileName: defaultName(for: shot))
    }

    @objc private func exportAllTapped() {
        guard lib.count > 0 else { return }
        savePanel(shots: lib.shots, fileName: lib.pdfFileName())
    }

    private func defaultName(for shot: Shot) -> String {
        let hm = shot.timeText.replacingOccurrences(of: ":", with: "")
        return "幕笔板书-\(shot.dayKey)-\(hm).pdf"
    }

    private func savePanel(shots: [Shot], fileName: String) {
        onBeforeModal?()
        panel.orderOut(nil)

        let sp = NSSavePanel()
        sp.title = "导出板书"
        sp.nameFieldStringValue = fileName
        sp.allowedContentTypes = [.pdf]
        sp.canCreateDirectories = true
        let resp = sp.runModal()

        if isVisible { panel.orderFrontRegardless() }
        onAfterModal?()

        guard resp == .OK, let url = sp.url else { return }
        if lib.exportPDF(shots, to: url) {
            onToast?(shots.count > 1 ? "已导出 \(shots.count) 张板书" : "已导出板书")
        } else {
            onToast?("导出失败")
        }
    }

    @objc private func deleteTapped() {
        guard let shot = currentShot else { return }
        onBeforeModal?()
        panel.orderOut(nil)

        let alert = NSAlert()
        alert.messageText = "删除这张板书？"
        alert.informativeText = "第 \(lib.sequence(of: shot)) 张 · \(shot.fullText)\n删除后无法恢复。"
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        let resp = alert.runModal()

        if isVisible { panel.orderFrontRegardless() }
        onAfterModal?()

        guard resp == .alertFirstButtonReturn else { return }
        lib.delete(shot)
        if selectedID == shot.id { selectedID = lib.shots.first?.id }
        if previewID == shot.id { previewID = nil }
        reload()
    }

    private func reveal(_ shot: Shot) {
        let url = lib.url(for: shot)
        hide()
        onReveal?(url)
    }
}
