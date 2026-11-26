import AppKit

/// 离屏渲染自检：不依赖屏幕录制权限，把工具栏 + 画布渲染成一张 PNG
enum DebugRender {

    static func run(hideLayer: Int? = nil) {
        let W: CGFloat = 1180
        let H: CGFloat = 760

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: W, height: H),
                              styleMask: [.borderless],
                              backing: .buffered, defer: false)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(white: 0.08, alpha: 1).cgColor
        window.contentView = root

        // 模拟一块"讲义"背景
        let canvas = CanvasView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        canvas.backgroundImage = mockSlide(size: CGSize(width: W, height: H))
        root.addSubview(canvas)
        canvas.loadDemo()
        if let idx = hideLayer, canvas.layers.indices.contains(idx) {
            canvas.setLayerVisibility(at: idx, visible: false)
        }

        // 工具栏
        let toolbar = ToolbarController()
        var barFrame = NSRect.zero
        if let bar = toolbar.panel.contentView {
            barFrame = NSRect(x: (W - bar.frame.width) / 2, y: 26,
                              width: bar.frame.width, height: bar.frame.height)
            bar.frame = barFrame
            root.addSubview(bar)
        }

        // 图层面板（展示用，取它的 contentView 渲染）
        let layerPanel = LayerPanelController()
        layerPanel.canvas = canvas
        layerPanel.reload()
        if let lp = layerPanel.panel.contentView {
            lp.frame = NSRect(x: barFrame.maxX - lp.frame.width, y: barFrame.maxY + 10,
                              width: lp.frame.width, height: lp.frame.height)
            root.addSubview(lp)
        }

        root.layoutSubtreeIfNeeded()

        guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else {
            NSLog("render: no rep")
            return
        }
        root.cacheDisplay(in: root.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            let suffix = hideLayer == nil ? "" : "-\(hideLayer!)"
            let url = URL(fileURLWithPath: "/tmp/screenink_preview\(suffix).png")
            try? data.write(to: url)
            NSLog("render: wrote \(url.path)")
        }
    }

    /// 快照合成自检：模拟 2x 屏幕截图 + 批注，验证缩放对齐
    static func runSnapshotTest() {
        let pointW: CGFloat = 1180
        let pointH: CGFloat = 760
        let scale: CGFloat = 2

        let canvas = CanvasView(frame: NSRect(x: 0, y: 0, width: pointW, height: pointH))
        canvas.loadDemo()

        // 造一张 2x 的"屏幕截图"
        let pxW = Int(pointW * scale), pxH = Int(pointH * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: pxW, height: pxH, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ctx.scaleBy(x: scale, y: scale)
        mockSlide(size: CGSize(width: pointW, height: pointH)).draw(in: CGRect(x: 0, y: 0, width: pointW, height: pointH))
        NSGraphicsContext.restoreGraphicsState()

        guard let base = ctx.makeImage() else { return }
        guard let out = Snapshotter.composite(base: base, layers: canvas.layers,
                                              screenSize: CGSize(width: pointW, height: pointH)) else {
            NSLog("snapshot test: composite failed")
            return
        }
        let rep = NSBitmapImageRep(cgImage: out)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: "/tmp/screenink_shot.png"))
            NSLog("snapshot test: wrote /tmp/screenink_shot.png \(out.width)x\(out.height)")
        }
    }

    /// 压感对照图：同一支笔、不同落笔力度下的线宽，外加一条模拟运笔的笔迹
    static func runPressureDemo() {
        let W: CGFloat = 900
        let H: CGFloat = 620
        let scale: CGFloat = 2

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int(W * scale), height: Int(H * scale),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            NSLog("pressure demo: no context")
            return
        }

        ctx.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

        // 底
        NSColor(srgbRed: 0.09, green: 0.11, blue: 0.15, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: W, height: H).fill()

        let title = "笔迹压感 · 落笔力度 → 线宽"
        (title as NSString).draw(at: CGPoint(x: 44, y: H - 58), withAttributes: [
            .font: NSFont.systemFont(ofSize: 26, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.92)
        ])
        let sub = "基准粗细 8px，压力 0.5 时等于基准；上下限约 0.6× ~ 1.3×"
        (sub as NSString).draw(at: CGPoint(x: 44, y: H - 86), withAttributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.45)
        ])

        let ink = NSColor(srgbRed: 0.95, green: 0.33, blue: 0.28, alpha: 1)
        let pressures: [CGFloat] = [0.05, 0.20, 0.40, 0.60, 0.80, 1.00]
        var y = H - 140

        for p in pressures {
            var s = Stroke(tool: .brush, color: ink, width: 8, start: CGPoint(x: 200, y: y))
            s.points = (0..<70).map { i in
                CGPoint(x: 200 + CGFloat(i) * 7.0, y: y + sin(CGFloat(i) / 9.0) * 7)
            }
            s.pressures = Array(repeating: p, count: 70)
            s.draw()

            let scaleFactor = InkPressure.widthScale(p, tool: .brush)
            let label = String(format: "%.2f", p)
            (label as NSString).draw(at: CGPoint(x: 130, y: y - 8), withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.62)
            ])
            let size = String(format: "%.1f px", 8 * scaleFactor)
            (size as NSString).draw(at: CGPoint(x: 700, y: y - 8), withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(0.38)
            ])
            y -= 52
        }

        // 模拟一次运笔：轻起笔画一个勾，再收锋
        var hand = Stroke(tool: .brush, color: NSColor(srgbRed: 0.28, green: 0.62, blue: 0.98, alpha: 1),
                          width: 10, start: CGPoint(x: 170, y: 96))
        hand.points = (0..<90).map { i in
            let t = CGFloat(i) / 89
            let x = 170 + t * 560
            let yy = 132 + sin(t * .pi * 1.6) * 54 - t * 18
            return CGPoint(x: x, y: yy)
        }
        hand.pressures = hand.points.indices.map { i in
            let t = CGFloat(i) / 89
            return min(1, max(0.06, 0.10 + 0.85 * sin(t * .pi) - 0.05 * cos(t * .pi * 6)))
        }
        hand.draw()

        (("模拟运笔：起笔 0.10 → 行笔 0.95 → 收锋 0.06") as NSString)
            .draw(at: CGPoint(x: 170, y: 36), withAttributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(0.42)
            ])

        NSGraphicsContext.restoreGraphicsState()

        guard let out = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: out)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: "/tmp/screenink_pressure.png"))
            NSLog("pressure demo: wrote /tmp/screenink_pressure.png")
        }
    }

    /// 手写样张：专挑最容易暴露样条毛病的三种输入（疏密不均 / 硬折笔 / 连笔小环）
    static func runHandwriteDemo() {
        let W: CGFloat = 920
        let H: CGFloat = 700
        let scale: CGFloat = 2

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int(W * scale), height: Int(H * scale),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            NSLog("handwrite demo: no context")
            return
        }

        ctx.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

        NSColor(srgbRed: 0.09, green: 0.11, blue: 0.15, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: W, height: H).fill()

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 24, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.92)
        ]
        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.45)
        ]
        let noteAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.38)
        ]

        ("手写笔迹 · 三种最挑剔的输入" as NSString)
            .draw(at: CGPoint(x: 44, y: H - 56), withAttributes: titleAttrs)
        ("向心 Catmull-Rom（α=0.5）· 端点镜像虚拟点 · 单次填充轮廓（不再分段描边）" as NSString)
            .draw(at: CGPoint(x: 44, y: H - 82), withAttributes: subAttrs)

        /// 由点距反推"运笔速度"：密＝慢＝粗，疏＝快＝细
        func pressures(_ pts: [CGPoint]) -> [CGFloat] {
            pts.indices.map { i in
                let gap = i == 0 ? 2 : hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
                let t = min(max((gap - 2) / 16, 0), 1)
                return 0.90 - 0.48 * t
            }
        }

        func panel(_ title: String, _ hint: String, _ pts: [CGPoint], _ color: NSColor) {
            guard let first = pts.first else { return }
            (title as NSString).draw(at: CGPoint(x: 44, y: first.y + 62), withAttributes: [
                .font: NSFont.systemFont(ofSize: 15, weight: .medium),
                .foregroundColor: color
            ])
            (hint as NSString).draw(at: CGPoint(x: 44, y: first.y + 42), withAttributes: noteAttrs)

            var s = Stroke(tool: .brush, color: color, width: 7, start: first)
            s.points = pts
            s.pressures = pressures(pts)
            s.draw()
        }

        // ① 疏密不均：慢写处点密、甩笔处点疏（真实采样就是这样）
        var uneven: [CGPoint] = []
        var x: CGFloat = 300
        for i in 0..<64 {
            let t = CGFloat(i) / 63
            uneven.append(CGPoint(x: x, y: 528 + sin(t * .pi * 3.2) * 40))
            x += 2.2 + 15 * (0.5 + 0.5 * sin(t * .pi * 7))
        }
        panel("① 疏密不均的运笔", "点距 2→17px 交替；不得出现棱角或速度突变",
              uneven, NSColor(srgbRed: 0.96, green: 0.72, blue: 0.26, alpha: 1))

        // ② 硬折笔：横 → 竖 → 斜，折角处点距不均（写汉字高频）
        var corner: [CGPoint] = []
        for i in 0...24 { corner.append(CGPoint(x: 300 + CGFloat(i) * 3, y: 372)) }
        for i in 1...20 { corner.append(CGPoint(x: 372, y: 372 + CGFloat(i) * 3.2)) }
        for i in 1...8 { corner.append(CGPoint(x: 372 + CGFloat(i) * 13, y: 436 + CGFloat(i) * 7)) }
        panel("② 硬折笔", "折角处不得外鼓、不得打小圈",
              corner, NSColor(srgbRed: 0.30, green: 0.72, blue: 0.98, alpha: 1))

        // ③ 连笔小环：草写的"α"形，自交一次
        var loop: [CGPoint] = []
        for i in 0...70 {
            let t = CGFloat(i) / 70
            let a = t * .pi * 2.6 - 1.2
            let r = 26 + 22 * sin(t * .pi)
            loop.append(CGPoint(x: 420 + t * 300 + cos(a) * r * 0.55,
                                y: 196 + sin(a) * r * 0.55 + t * 24))
        }
        panel("③ 连笔绕圈", "自交处不得打结、不得抖成锯齿",
              loop, NSColor(srgbRed: 0.42, green: 0.82, blue: 0.45, alpha: 1))

        ("已修：拖动中只画出起笔一个点（几何缓存卡在首帧）" as NSString)
            .draw(at: CGPoint(x: 44, y: 44), withAttributes: noteAttrs)

        NSGraphicsContext.restoreGraphicsState()

        guard let out = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: out)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: "/tmp/screenink_handwrite.png"))
            NSLog("handwrite demo: wrote /tmp/screenink_handwrite.png")
        }
    }

    /// 板书库：造几张假板书，渲染缩略图墙（preview=true 渲染大图预览）
    static func runGalleryDemo(preview: Bool, empty: Bool = false) {
        let lib = ShotLibrary.shared
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("screenink-gallery-demo", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        lib.useDirectory(dir)

        let titles = ["一、弱电解质的电离平衡", "二、水的电离与溶液 pH",
                      "三、盐类水解与沉淀溶解", "四、酸碱中和滴定曲线",
                      "例题：缓冲溶液的配制", "五、难溶电解质的 Ksp",
                      "作业讲评：电离度计算"]
        let cal = Calendar.current
        let now = Date()
        var ids: [UUID] = []

        for (i, title) in titles.enumerated() where !empty {
            let dayOffset = i < 4 ? 0 : (i < 6 ? -1 : -3)
            let date = cal.date(byAdding: .day, value: dayOffset, to: now)?
                .addingTimeInterval(Double(-i * 620)) ?? now
            guard let img = boardImage(title: title, index: i, w: 1280, h: 800) else { continue }
            if let shot = lib.add(image: img, pointSize: CGSize(width: 640, height: 400),
                                  createdAt: date) {
                ids.append(shot.id)
            }
        }

        let gallery = GalleryController()
        gallery.show(on: NSScreen.main)
        if preview, let id = ids.first { gallery.openPreview(id) }

        // 顺手导出一份 PDF，方便检查版面
        if !empty {
            _ = lib.exportPDF(lib.shots, to: URL(fileURLWithPath: "/tmp/screenink_boards.pdf"))
        }

        let W = gallery.panel.frame.width
        let H = gallery.panel.frame.height

        let root = NSView(frame: NSRect(x: 0, y: 0, width: W + 140, height: H + 120))
        root.wantsLayer = true
        let backdrop = NSImageView(frame: root.bounds)
        backdrop.image = mockSlide(size: root.frame.size)
        backdrop.imageScaling = .scaleAxesIndependently
        root.addSubview(backdrop)

        if let c = gallery.panel.contentView {
            c.frame = NSRect(x: 70, y: 60, width: W, height: H)
            root.addSubview(c)
        }

        root.layoutSubtreeIfNeeded()
        guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return }
        root.cacheDisplay(in: root.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            let name: String
            if empty { name = "/tmp/screenink_gallery-empty.png" }
            else if preview { name = "/tmp/screenink_gallery-preview.png" }
            else { name = "/tmp/screenink_gallery.png" }
            try? data.write(to: URL(fileURLWithPath: name))
            NSLog("gallery demo: wrote \(name)")
        }
        gallery.hide()
        try? FileManager.default.removeItem(at: dir)
    }

    /// 假板书：深色底板 + 标题 + 几笔彩色批注
    private static func boardImage(title: String, index: Int, w: Int, h: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

        let rect = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h))
        let tops: [(CGFloat, CGFloat, CGFloat)] = [
            (0.10, 0.13, 0.22), (0.12, 0.15, 0.26), (0.09, 0.16, 0.24),
            (0.14, 0.12, 0.22), (0.10, 0.18, 0.20), (0.13, 0.14, 0.24),
            (0.11, 0.17, 0.22)
        ]
        let c = tops[index % tops.count]
        NSGradient(colors: [
            NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1),
            NSColor(srgbRed: c.0 + 0.08, green: c.1 + 0.10, blue: c.2 + 0.14, alpha: 1)
        ])?.draw(in: rect, angle: -80)

        (title as NSString).draw(at: CGPoint(x: 72, y: CGFloat(h) - 118), withAttributes: [
            .font: NSFont.systemFont(ofSize: 38, weight: .bold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.92)
        ])

        // 正文行
        var y = CGFloat(h) - 210
        for k in 0..<4 {
            let line = ["c(H⁺) = √(Ka·c)", "Kw = 1.0×10⁻¹⁴ (25 °C)",
                        "水解常数 Kh = Kw / Ka", "滴定突跃范围 pH 4.3 ~ 6.2"][k]
            (line as NSString).draw(at: CGPoint(x: 96, y: y), withAttributes: [
                .font: NSFont.systemFont(ofSize: 24, weight: .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(0.70)
            ])
            y -= 58
        }

        // 批注：一条手写圈 + 下划线
        let ink: [NSColor] = [
            NSColor(srgbRed: 0.95, green: 0.33, blue: 0.28, alpha: 1),
            NSColor(srgbRed: 0.99, green: 0.83, blue: 0.18, alpha: 1),
            NSColor(srgbRed: 0.30, green: 0.78, blue: 0.98, alpha: 1)
        ]
        var wave = Stroke(tool: .brush, color: ink[index % ink.count], width: 7,
                          start: CGPoint(x: 96, y: y + 26))
        wave.points = (0..<46).map { i in
            CGPoint(x: 96 + CGFloat(i) * 12,
                    y: y + 26 + sin(CGFloat(i) / 5.5) * 22)
        }
        wave.pressures = wave.points.indices.map { i in
            let t = CGFloat(i) / 45
            return 0.15 + 0.75 * sin(t * .pi)
        }
        wave.draw()

        var box = Stroke(tool: .rect, color: ink[(index + 1) % ink.count], width: 5,
                         start: CGPoint(x: CGFloat(w) - 420, y: CGFloat(h) - 250))
        box.end = CGPoint(x: CGFloat(w) - 60, y: CGFloat(h) - 400)
        box.draw()

        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    private static func mockSlide(size: CGSize) -> NSImage {
        let img = NSImage(size: size)
        img.lockFocus()
        defer { img.unlockFocus() }

        let rect = CGRect(origin: .zero, size: size)
        let gradient = NSGradient(colors: [
            NSColor(srgbRed: 0.10, green: 0.13, blue: 0.22, alpha: 1),
            NSColor(srgbRed: 0.16, green: 0.22, blue: 0.34, alpha: 1)
        ])!
        gradient.draw(in: rect, angle: -90)

        let title = "第三章  水溶液中的离子反应"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 40, weight: .bold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.92)
        ]
        (title as NSString).draw(at: CGPoint(x: 90, y: size.height - 120), withAttributes: attrs)

        let body: [String] = [
            "一、弱电解质的电离平衡",
            "二、水的电离与溶液的 pH",
            "三、盐类水解与沉淀溶解平衡",
            "四、酸碱中和滴定曲线分析"
        ]
        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 24, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.72)
        ]
        for (i, line) in body.enumerated() {
            (line as NSString).draw(at: CGPoint(x: 110, y: size.height - 220 - CGFloat(i) * 62),
                                    withAttributes: bodyAttrs)
        }
        return img
    }
}
