import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, CanvasDelegate {

    private var statusItem: NSStatusItem!
    private var toolbar: ToolbarController!
    private var overlays: [OverlayController] = []
    private var gallery: GalleryController!

    private var annotating = false
    private var ghost = false
    private var frozen = false

    private let engine = InkEngine.shared

    // MARK: - 启动

    func applicationDidFinishLaunching(_ notification: Notification) {
        engine.load()
        NSApp.setActivationPolicy(.accessory)

        setupStatusItem()
        setupToolbar()
        setupGallery()
        setupHotKeys()

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)

        // 调试用：SCREENINK_AUTOSTART=1 启动即进入批注；再加 SCREENINK_DEMO=1 画几笔样张
        let env = ProcessInfo.processInfo.environment

        if env["SCREENINK_SELFTEST"] == "1" {
            SelfTest.run()
            return
        }

        if env["SCREENINK_SHOTTEST"] == "1" {
            DebugRender.runSnapshotTest()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
            return
        }

        if env["SCREENINK_HANDWRITE"] == "1" {
            DebugRender.runHandwriteDemo()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NSApp.terminate(nil) }
            return
        }

        if env["SCREENINK_PRESSURE"] == "1" {
            DebugRender.runPressureDemo()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
            return
        }

        if env["SCREENINK_GALLERYDIAG"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self.startAnnotating()

                // 用临时库，别把假板书塞进真实板书库
                let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
                    .appendingPathComponent("screenink-gdiag", isDirectory: true)
                try? FileManager.default.removeItem(at: tmp)
                ShotLibrary.shared.useDirectory(tmp)

                // 造两张假板书，验证"入库 → 打开面板 → 收起"这条链路
                for i in 0..<2 {
                    if let img = Self.diagImage(index: i) {
                        ShotLibrary.shared.add(image: img,
                                               pointSize: CGSize(width: 640, height: 400))
                    }
                }

                self.toggleGallery()
                var lines: [String] = []
                let g = self.gallery!
                lines.append("gallery visible=\(g.isVisible) frame=\(g.panel.frame) level=\(g.panel.level.rawValue)")
                lines.append("shots=\(ShotLibrary.shared.count) dir=\(ShotLibrary.shared.directory.path)")
                lines.append("overlayLevel=\(self.overlays.first?.window.level.rawValue ?? -1)")
                lines.append("overlayVisible=\(self.overlays.first?.window.isVisible ?? false)")

                self.toggleGallery()
                lines.append("afterClose visible=\(g.isVisible)")
                lines.append("overlayVisibleAfter=\(self.overlays.first?.window.isVisible ?? false)")

                try? lines.joined(separator: "\n").write(toFile: "/tmp/screenink_gallerydiag.txt",
                                                         atomically: true, encoding: .utf8)
                try? FileManager.default.removeItem(at: tmp)
                NSApp.terminate(nil)
            }
            return
        }

        if env["SCREENINK_GALLERY"] != nil {
            DebugRender.runGalleryDemo(preview: env["SCREENINK_GALLERY"] == "2",
                                       empty: env["SCREENINK_GALLERY"] == "3")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
            return
        }

        if env["SCREENINK_RENDER"] != nil {
            let mode = env["SCREENINK_RENDER"] ?? "1"
            DebugRender.run(hideLayer: mode == "2" ? 1 : nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
            return
        }

        if env["SCREENINK_DIAG"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self.startAnnotating()
                // 多屏图层同步检查：新建一层 + 切回第 0 层
                self.forAllCanvases { $0.addLayer() }
                self.forAllCanvases { $0.selectLayer(0) }

                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    var lines: [String] = []
                    lines.append("screens=\(NSScreen.screens.count) main=\(NSScreen.main?.frame.debugDescription ?? "nil")")
                    for o in self.overlays {
                        lines.append("overlay frame=\(o.window.frame) level=\(o.window.level.rawValue) visible=\(o.window.isVisible) key=\(o.window.isKeyWindow) layers=\(o.canvas.layers.count) active=\(o.canvas.activeLayerIndex) visibleStrokes=\(o.canvas.visibleStrokeCount)")
                    }
                    lines.append("toolbar frame=\(self.toolbar.panel.frame) visible=\(self.toolbar.panel.isVisible) level=\(self.toolbar.panel.level.rawValue)")
                    lines.append("NSApp.windows=\(NSApp.windows.count)")
                    for w in NSApp.windows {
                        lines.append("  win frame=\(w.frame) visible=\(w.isVisible) level=\(w.level.rawValue) class=\(type(of: w))")
                    }
                    try? lines.joined(separator: "\n").write(toFile: "/tmp/screenink_diag.txt", atomically: true, encoding: .utf8)
                    NSApp.terminate(nil)
                }
            }
            return
        }

        if env["SCREENINK_AUTOSTART"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self.startAnnotating()
                if env["SCREENINK_DEMO"] == "1" {
                    self.keyOverlay?.canvas.loadDemo()
                }
            }
        } else if !UserDefaults.standard.bool(forKey: "ink.welcomed") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.showWelcome() }
        }
    }

    private func showWelcome() {
        UserDefaults.standard.set(true, forKey: "ink.welcomed")
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "幕笔已就绪"
        alert.informativeText = """
        点菜单栏的铅笔图标，或按 ⌃⌥D 开始全屏批注。

        ⌃⌥D  开始 / 结束批注      ⌃⌥F  冻结画面
        ⌃⌥G  幽灵模式（鼠标穿透）  ⌃⌥S  快照存板书库
        ⌃⌥L  板书库（缩略图墙）    ⌃⌥X  清屏
        ⌃⌥Z  撤销                ⌃⌥N  新建图层
        ⌃⌥H  显隐当前层           ⌃⌥P  压感开关
        Esc 或右键  退出批注       1–9  切换工具
        """
        alert.addButton(withTitle: "开始批注")
        alert.addButton(withTitle: "稍后")
        if alert.runModal() == .alertFirstButtonReturn {
            startAnnotating()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "pencil.and.outline", accessibilityDescription: "幕笔")
            img?.isTemplate = true
            button.image = img
            button.imagePosition = .imageOnly
            button.toolTip = "幕笔 · 屏幕批注"
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    private func setupToolbar() {
        toolbar = ToolbarController()

        toolbar.onTool = { [weak self] tool in
            self?.engine.tool = tool
            self?.refreshCursors()
        }
        toolbar.onColor = { [weak self] color in
            self?.engine.color = color
        }
        toolbar.onWidth = { [weak self] idx in
            self?.engine.sizeIndex = idx
        }
        toolbar.onUndo = { [weak self] in self?.keyOverlay?.canvas.undo() }
        toolbar.onRedo = { [weak self] in self?.keyOverlay?.canvas.redo() }
        toolbar.onClear = { [weak self] in self?.clearAll() }
        toolbar.onFreeze = { [weak self] in self?.toggleFreeze() }
        toolbar.onSnapshot = { [weak self] in self?.takeSnapshot() }
        toolbar.onGhost = { [weak self] in self?.toggleGhost() }
        toolbar.onClose = { [weak self] in self?.exitAnnotating() }
        toolbar.onGallery = { [weak self] in self?.toggleGallery() }

        // 图层：所有屏幕同步，保证多屏结构一致
        toolbar.canvasProvider = { [weak self] in self?.keyOverlay?.canvas }
        toolbar.onAddLayer = { [weak self] in self?.forAllCanvases { $0.addLayer() } }
        toolbar.onDeleteLayer = { [weak self] idx in self?.forAllCanvases { $0.deleteLayer(at: idx) } }
        toolbar.onToggleLayer = { [weak self] idx, vis in
            self?.forAllCanvases { $0.setLayerVisibility(at: idx, visible: vis) }
        }
        toolbar.onSelectLayer = { [weak self] idx in self?.forAllCanvases { $0.selectLayer(idx) } }
    }

    private func forAllCanvases(_ body: (CanvasView) -> Void) {
        guard annotating else { return }
        for o in overlays { body(o.canvas) }
    }

    // MARK: - 板书库

    private func setupGallery() {
        gallery = GalleryController()

        // 系统对话框（保存 / 确认）层级比浮层低，弹之前先把浮层收起来
        gallery.onBeforeModal = { [weak self] in self?.suspendFloatingUI(true) }
        gallery.onAfterModal = { [weak self] in self?.suspendFloatingUI(false) }
        gallery.onHide = { [weak self] in self?.toolbar.setGalleryActive(false) }
        gallery.shouldIgnoreOutsideClick = { [weak self] p in
            self?.toolbar.panel.frame.insetBy(dx: -4, dy: -4).contains(p) ?? false
        }
        gallery.onToast = { [weak self] text in
            guard let self = self, let s = self.keyOverlay?.screen ?? NSScreen.main else { return }
            Toast.show(text: text, image: nil, on: s)
        }
        gallery.onReveal = { [weak self] url in
            // 浮层盖住 Finder 就没意义了，先退出批注
            if self?.annotating == true { self?.exitAnnotating() }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    @objc private func toggleGallery() {
        guard let gallery = gallery else { return }
        if gallery.isVisible {
            gallery.hide()
            return
        }
        toolbar.collapsePanels()
        gallery.show(on: NSScreen.main ?? NSScreen.screens.first)
        toolbar.setGalleryActive(true)
    }

    private func suspendFloatingUI(_ suspend: Bool) {
        guard annotating else { return }
        for o in overlays {
            if suspend { o.window.orderOut(nil) } else { o.show(ghost: ghost) }
        }
        if suspend {
            toolbar.panel.orderOut(nil)
        } else if let s = toolbar.panel.screen ?? NSScreen.main ?? NSScreen.screens.first {
            toolbar.show(on: s)
        }
    }

    private func setupHotKeys() {
        let mods = controlKey | optionKey
        HotKeyCenter.shared.register([
            (id: 1, key: KeyCode.d, mods: mods, action: { [weak self] in self?.toggleAnnotating() }),
            (id: 2, key: KeyCode.g, mods: mods, action: { [weak self] in self?.toggleGhost() }),
            (id: 3, key: KeyCode.f, mods: mods, action: { [weak self] in self?.toggleFreeze() }),
            (id: 4, key: KeyCode.s, mods: mods, action: { [weak self] in self?.takeSnapshot() }),
            (id: 5, key: KeyCode.x, mods: mods, action: { [weak self] in self?.clearAll() }),
            (id: 6, key: KeyCode.z, mods: mods, action: { [weak self] in self?.keyOverlay?.canvas.undo() }),
            (id: 7, key: KeyCode.n, mods: mods, action: { [weak self] in
                self?.forAllCanvases { $0.addLayer() }
            }),
            (id: 8, key: KeyCode.h, mods: mods, action: { [weak self] in
                guard let c = self?.keyOverlay?.canvas else { return }
                let vis = c.layers[safe: c.activeLayerIndex]?.isVisible ?? true
                self?.forAllCanvases { $0.setLayerVisibility(at: c.activeLayerIndex, visible: !vis) }
            }),
            (id: 9, key: KeyCode.p, mods: mods, action: { [weak self] in
                self?.togglePressureMode()
            }),
            (id: 10, key: KeyCode.l, mods: mods, action: { [weak self] in
                self?.toggleGallery()
            })
        ])
    }

    // MARK: - 压感

    @objc private func togglePressureMode() {
        engine.pressureMode = engine.pressureMode == .auto ? .constant : .auto
        syncPressureSetting()
        if annotating, let s = keyOverlay?.screen ?? NSScreen.main {
            Toast.show(text: engine.pressureMode == .auto
                       ? "压感已开：笔压 / 运笔速度"
                       : "压感已关：恒定线宽", image: nil, on: s)
        }
    }

    @objc private func setPressureAuto() {
        engine.pressureMode = .auto
        syncPressureSetting()
    }

    @objc private func setPressureConstant() {
        engine.pressureMode = .constant
        syncPressureSetting()
    }

    @objc private func setPressureSensitivity(_ sender: NSMenuItem) {
        guard let n = sender.representedObject as? NSNumber else { return }
        engine.pressureSensitivity = CGFloat(n.doubleValue)
    }

    /// 压感开启时关掉鼠标事件合并：数位板的高采样率才吃得进来，笔迹才细腻
    private func syncPressureSetting() {
        setMouseCoalescing(!(annotating && engine.pressureMode == .auto))
    }

    /// 新 SDK 已不再暴露 setMouseCoalescingEnabled:，动态调用一次，取不到就跳过
    private func setMouseCoalescing(_ enabled: Bool) {
        let sel = NSSelectorFromString("setMouseCoalescingEnabled:")
        guard let meta = object_getClass(NSEvent.self),
              class_respondsToSelector(meta, sel) else { return }
        typealias Fn = @convention(c) (AnyClass, Selector, Bool) -> Void
        let imp = class_getMethodImplementation(meta, sel)
        unsafeBitCast(imp, to: Fn.self)(NSEvent.self, sel, enabled)
    }

    // MARK: - 菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        add(menu, annotating ? "结束批注" : "开始批注…", #selector(toggleAnnotating), "⌃⌥D")
        add(menu, (frozen ? "取消冻结" : "冻结画面"), #selector(toggleFreeze), "⌃⌥F", enabled: annotating)
        add(menu, (ghost ? "退出幽灵模式" : "幽灵模式（鼠标穿透）"), #selector(toggleGhost), "⌃⌥G", enabled: annotating)
        menu.addItem(.separator())
        add(menu, "拍快照（存板书库 + 剪贴板）", #selector(takeSnapshot), "⌃⌥S", enabled: annotating)
        add(menu, "板书库…", #selector(toggleGallery), "⌃⌥L")
        add(menu, "清屏", #selector(clearAll), "⌃⌥X", enabled: annotating)
        add(menu, "撤销", #selector(menuUndo), "⌃⌥Z", enabled: annotating)
        menu.addItem(.separator())
        add(menu, "新建图层", #selector(menuAddLayer), "⌃⌥N", enabled: annotating)
        add(menu, "显示 / 隐藏当前图层", #selector(menuToggleLayer), "⌃⌥H", enabled: annotating)
        menu.addItem(.separator())
        menu.addItem(makePressureMenu())
        menu.addItem(.separator())
        add(menu, "屏幕录制权限设置…", #selector(openPrivacy), "")
        add(menu, "关于幕笔", #selector(showAbout), "")
        menu.addItem(.separator())
        add(menu, "退出幕笔", #selector(quit), "⌘Q")
    }

    private func add(_ menu: NSMenu, _ title: String, _ sel: Selector,
                     _ shortcut: String, enabled: Bool = true) {
        let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        if !shortcut.isEmpty {
            let attr = NSMutableAttributedString(string: title)
            attr.append(NSAttributedString(string: "   \(shortcut)", attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor
            ]))
            item.attributedTitle = attr
        }
        menu.addItem(item)
    }

    private func makePressureMenu() -> NSMenuItem {
        let root = NSMenuItem(title: "笔迹压感", action: nil, keyEquivalent: "")
        let sub = NSMenu(title: "笔迹压感")
        sub.autoenablesItems = false

        let auto = NSMenuItem(title: "压感（笔压 / 运笔速度）",
                              action: #selector(setPressureAuto), keyEquivalent: "")
        auto.target = self
        auto.state = engine.pressureMode == .auto ? .on : .off
        sub.addItem(auto)

        let flat = NSMenuItem(title: "恒定线宽",
                              action: #selector(setPressureConstant), keyEquivalent: "")
        flat.target = self
        flat.state = engine.pressureMode == .constant ? .on : .off
        sub.addItem(flat)

        sub.addItem(.separator())

        let options: [(String, CGFloat)] = [("柔和", 0.6), ("标准", 1.0), ("强烈", 1.5)]
        for (title, value) in options {
            let item = NSMenuItem(title: "灵敏度 · \(title)",
                                  action: #selector(setPressureSensitivity(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = NSNumber(value: Double(value))
            item.state = abs(engine.pressureSensitivity - value) < 0.01 ? .on : .off
            sub.addItem(item)
        }

        root.submenu = sub
        return root
    }

    // MARK: - 批注模式

    @objc private func toggleAnnotating() {
        annotating ? exitAnnotating() : startAnnotating()
    }

    private func startAnnotating() {
        guard !annotating else { return }
        annotating = true
        ghost = false
        frozen = false
        gallery?.hide()

        buildOverlays()
        for o in overlays { o.show(ghost: false) }

        let anchor = NSScreen.main ?? NSScreen.screens.first
        if let s = anchor { toolbar.show(on: s) }
        toolbar.refreshStyle()
        toolbar.setFreezeActive(false)
        toolbar.setGhostDimmed(false)

        NSApp.activate(ignoringOtherApps: true)
        overlays.first(where: { $0.screen == anchor })?.makeKey()
        updateStatusIcon()
        syncPressureSetting()
    }

    private func exitAnnotating() {
        guard annotating else { return }
        annotating = false
        ghost = false
        frozen = false
        gallery?.hide()
        for o in overlays {
            o.canvas.backgroundImage = nil
            o.hide()
        }
        overlays.removeAll()
        toolbar.hide()
        toolbar.setFreezeActive(false)
        toolbar.setGhostDimmed(false)
        updateStatusIcon()
        syncPressureSetting()
    }

    private func buildOverlays() {
        for o in overlays { o.hide() }
        overlays.removeAll()
        for screen in NSScreen.screens {
            let o = OverlayController(screen: screen)
            o.delegate = self
            overlays.append(o)
        }
    }

    @objc private func screensChanged() {
        guard annotating else { return }
        var preserved: [String: ([Layer], Int)] = [:]
        for o in overlays {
            let st = o.canvas.exportLayers()
            preserved[frameKey(o.screen)] = (st.layers, st.active)
        }
        buildOverlays()
        for o in overlays {
            o.show(ghost: ghost)
            if let st = preserved[frameKey(o.screen)] {
                o.canvas.restoreLayers(st.0, active: st.1)
            }
        }
        if let s = NSScreen.main { toolbar.show(on: s) }
    }

    private func frameKey(_ s: NSScreen) -> String {
        "\(Int(s.frame.origin.x)),\(Int(s.frame.origin.y)),\(Int(s.frame.width)),\(Int(s.frame.height))"
    }

    private var keyOverlay: OverlayController? {
        if let w = NSApp.keyWindow, let o = overlays.first(where: { $0.window === w }) { return o }
        if let m = NSScreen.main, let o = overlays.first(where: { $0.screen.frame == m.frame }) { return o }
        return overlays.first
    }

    private func refreshCursors() {
        for o in overlays { o.window.invalidateCursorRects(for: o.canvas) }
    }

    // MARK: - 幽灵 / 冻结

    @objc private func toggleGhost() {
        guard annotating else { return }
        ghost.toggle()
        if ghost && frozen { exitFreeze() }
        for o in overlays { o.window.ignoresMouseEvents = ghost }
        toolbar.setGhostDimmed(ghost)
        if ghost {
            // 鼠标穿透 + 键盘交还给下层 App，便于边投影边翻页
            if #available(macOS 14.0, *) { NSApp.deactivate() }
        } else {
            NSApp.activate(ignoringOtherApps: true)
            keyOverlay?.makeKey()
        }
        updateStatusIcon()
    }

    @objc private func toggleFreeze() {
        guard annotating else { return }
        if frozen { exitFreeze(); return }
        if ghost { toggleGhost() }

        var failed = false
        for o in overlays {
            Snapshotter.capture(screen: o.screen) { [weak self] cg in
                guard let self = self else { return }
                guard let cg = cg else {
                    if !failed {
                        failed = true
                        Toast.show(text: "需要「屏幕录制」权限才能冻结画面", image: nil,
                                   on: o.screen)
                    }
                    return
                }
                o.canvas.backgroundImage = NSImage(cgImage: cg, size: o.screen.frame.size)
                o.canvas.needsDisplay = true
                o.window.invalidateShadow()
                self.frozen = true
                self.toolbar.setFreezeActive(true)
                self.updateStatusIcon()
            }
        }
    }

    private func exitFreeze() {
        frozen = false
        for o in overlays {
            o.canvas.backgroundImage = nil
            o.canvas.needsDisplay = true
        }
        toolbar.setFreezeActive(false)
        updateStatusIcon()
    }

    // MARK: - 其它动作

    @objc private func clearAll() {
        guard annotating else { return }
        for o in overlays { o.canvas.clearAll() }
        if frozen { exitFreeze() }
    }

    @objc private func menuUndo() {
        keyOverlay?.canvas.undo()
    }

    @objc private func menuAddLayer() {
        forAllCanvases { $0.addLayer() }
    }

    @objc private func menuToggleLayer() {
        guard let c = keyOverlay?.canvas,
              let layer = c.layers[safe: c.activeLayerIndex] else { return }
        let target = !layer.isVisible
        forAllCanvases { $0.setLayerVisibility(at: c.activeLayerIndex, visible: target) }
    }

    @objc private func takeSnapshot() {
        guard annotating, let o = keyOverlay else { return }
        let layers = o.canvas.layers

        // 冻结状态下必须以冻结底图为底，否则会拍到冻结之后变化的实时画面
        if frozen, let base = o.canvas.backgroundCGImage {
            finishSnapshot(base: base, layers: layers, screen: o.screen)
            return
        }

        Snapshotter.capture(screen: o.screen) { [weak self] cg in
            guard let cg = cg else {
                Toast.show(text: "需要「屏幕录制」权限才能生成快照", image: nil, on: o.screen)
                return
            }
            self?.finishSnapshot(base: cg, layers: layers, screen: o.screen)
        }
    }

    private func finishSnapshot(base: CGImage, layers: [Layer], screen: NSScreen) {
        let composed = Snapshotter.composite(base: base, layers: layers,
                                             screenSize: screen.frame.size) ?? base
        Snapshotter.copyToPasteboard(composed)

        ShotLibrary.shared.addAsync(image: composed, pointSize: screen.frame.size) { [weak self] shot in
            guard self != nil else { return }
            let lib = ShotLibrary.shared
            let text: String
            if let shot = shot {
                text = "已存入板书库 · 第 \(lib.sequence(of: shot)) 张（⌃⌥L 查看）"
            } else {
                text = "已复制到剪贴板（入库失败）"
            }
            Toast.show(text: text, image: composed, on: screen)
        }
    }

    @objc private func openPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "幕笔 ScreenInk 1.3.1"
        alert.informativeText = """
        屏幕批注复刻版（对标 ScreenBrush）

        快捷键
        ⌃⌥D  开始 / 结束批注
        ⌃⌥F  冻结画面
        ⌃⌥G  幽灵模式（鼠标穿透）
        ⌃⌥S  快照（存板书库 + 剪贴板）
        ⌃⌥L  板书库（缩略图墙 / 导出 PDF）
        ⌃⌥X  清屏
        ⌃⌥Z  撤销
        ⌃⌥N  新建图层
        ⌃⌥H  显隐当前图层
        ⌃⌥P  压感开关
        Esc  退出批注    右键  退出批注
        1–9  切换工具

        压感：接数位板时读真实笔压；用鼠标或触控板时按运笔速度模拟
        （快则细、慢则粗）。要恒定线宽按 ⌃⌥P 切换。

        板书库：每次快照自动入库，按日期分组留成缩略图墙，
        可复制、单张导出、全部导出 PDF。
        """
        alert.runModal()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func updateStatusIcon() {
        let name = annotating ? (ghost ? "eye.slash" : "pencil.and.outline") : "pencil.and.outline"
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "幕笔")
        img?.isTemplate = true
        statusItem.button?.image = img
        statusItem.button?.appearsDisabled = false
        statusItem.button?.toolTip = annotating ? "幕笔 · 批注中" : "幕笔 · 屏幕批注"
    }

    // MARK: - CanvasDelegate

    func canvasDidRequestExit() {
        exitAnnotating()
    }

    /// 诊断用假图
    private static func diagImage(index: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: 1280, height: 800, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.setFillColor(CGColor(red: index == 0 ? 0.10 : 0.14,
                                 green: 0.12, blue: 0.24, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 1280, height: 800))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.8))
        ctx.fill(CGRect(x: 80, y: 600, width: 700, height: 40))
        return ctx.makeImage()
    }
}
