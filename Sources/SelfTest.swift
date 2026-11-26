import AppKit

/// 无头功能自测：用合成鼠标事件驱动 CanvasView，验证绘制 / 撤销 / 橡皮 / 文字
enum SelfTest {

    static func run() {
        var log: [String] = []
        var passed = 0
        var failed = 0

        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if ok { passed += 1; log.append("PASS  \(name)") }
            else { failed += 1; log.append("FAIL  \(name)  \(detail)") }
        }

        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        let canvas = CanvasView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        win.contentView = canvas

        func ev(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: win.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }

        /// 带受控时间戳的事件：压感靠"运笔速度"推算，时间间隔必须能控制
        func evt(_ type: NSEvent.EventType, _ p: NSPoint, t: TimeInterval) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                               timestamp: t, windowNumber: win.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }

        let engine = InkEngine.shared

        // 1. 画笔
        engine.tool = .brush
        canvas.mouseDown(with: ev(.leftMouseDown, NSPoint(x: 100, y: 100)))
        for i in 0..<20 {
            canvas.mouseDragged(with: ev(.leftMouseDragged, NSPoint(x: 100 + CGFloat(i) * 10,
                                                                    y: 100 + CGFloat(i) * 6)))
        }
        canvas.mouseUp(with: ev(.leftMouseUp, NSPoint(x: 290, y: 214)))
        check("画笔：一笔入栈", canvas.strokes.count == 1, "count=\(canvas.strokes.count)")
        check("画笔：点数足够", (canvas.strokes.first?.points.count ?? 0) > 10,
              "pts=\(canvas.strokes.first?.points.count ?? 0)")

        // 2. 撤销 / 重做
        canvas.undo()
        check("撤销：清空", canvas.strokes.isEmpty)
        canvas.redo()
        check("重做：恢复", canvas.strokes.count == 1)

        // 3. 矩形（带 shift 约束）
        engine.tool = .rect
        canvas.mouseDown(with: ev(.leftMouseDown, NSPoint(x: 400, y: 100)))
        canvas.mouseDragged(with: ev(.leftMouseDragged, NSPoint(x: 600, y: 260)))
        canvas.mouseUp(with: ev(.leftMouseUp, NSPoint(x: 600, y: 260)))
        check("矩形：入栈", canvas.strokes.count == 2, "count=\(canvas.strokes.count)")
        check("矩形：类型正确", canvas.strokes.last?.tool == .rect)

        // 4. 箭头
        engine.tool = .arrow
        canvas.mouseDown(with: ev(.leftMouseDown, NSPoint(x: 120, y: 420)))
        canvas.mouseDragged(with: ev(.leftMouseDragged, NSPoint(x: 320, y: 500)))
        canvas.mouseUp(with: ev(.leftMouseUp, NSPoint(x: 320, y: 500)))
        check("箭头：入栈", canvas.strokes.count == 3)

        // 5. 橡皮：切断画笔轨迹（部分擦除 → 段数增加、总点数减少）
        let brushPtsBefore = canvas.strokes.filter { $0.tool == .brush }.reduce(0) { $0 + $1.points.count }
        engine.tool = .eraser
        canvas.mouseDown(with: ev(.leftMouseDown, NSPoint(x: 150, y: 130)))
        canvas.mouseDragged(with: ev(.leftMouseDragged, NSPoint(x: 200, y: 170)))
        canvas.mouseUp(with: ev(.leftMouseUp, NSPoint(x: 200, y: 170)))
        let brushStrokes = canvas.strokes.filter { $0.tool == .brush }
        let brushPtsAfter = brushStrokes.reduce(0) { $0 + $1.points.count }
        check("橡皮：画笔被切断", brushPtsAfter < brushPtsBefore,
              "before=\(brushPtsBefore) after=\(brushPtsAfter) segs=\(brushStrokes.count)")
        check("橡皮：切断后压力与点仍对齐",
              brushStrokes.allSatisfy { $0.pressures.isEmpty || $0.pressures.count == $0.points.count },
              "\(brushStrokes.map { "\($0.pressures.count)/\($0.points.count)" })")

        // 5b. 橡皮：整块图形被擦掉
        canvas.mouseDown(with: ev(.leftMouseDown, NSPoint(x: 500, y: 100)))
        canvas.mouseUp(with: ev(.leftMouseUp, NSPoint(x: 500, y: 100)))
        check("橡皮：矩形被整体擦除", !canvas.strokes.contains { $0.tool == .rect })

        // 6. 文字
        engine.tool = .text
        canvas.mouseDown(with: ev(.leftMouseDown, NSPoint(x: 120, y: 260)))
        let field = canvas.subviews.compactMap { $0 as? NSTextField }.first
        check("文字：出现输入框", field != nil)
        field?.stringValue = "自测文字"
        canvas.commitText()
        check("文字：提交成图形", canvas.strokes.last?.tool == .text && canvas.strokes.last?.text == "自测文字")

        // 7. 激光笔（不崩、不写入 strokes）
        engine.tool = .laser
        let before = canvas.strokes.count
        canvas.mouseDown(with: ev(.leftMouseDown, NSPoint(x: 300, y: 300)))
        canvas.mouseDragged(with: ev(.leftMouseDragged, NSPoint(x: 360, y: 320)))
        canvas.mouseUp(with: ev(.leftMouseUp, NSPoint(x: 360, y: 320)))
        check("激光笔：不落笔迹", canvas.strokes.count == before)

        // 8. 清屏
        canvas.clearAll()
        check("清屏：清空", canvas.strokes.isEmpty)
        canvas.undo()
        check("清屏后可撤销", !canvas.strokes.isEmpty)

        // 8b. 图层：默认一层
        check("图层：默认 1 层", canvas.layers.count == 1 && canvas.activeLayerIndex == 0,
              "count=\(canvas.layers.count)")

        // 8c. 新建图层 → 成为当前层，绘制只落在当前层
        canvas.addLayer()
        check("图层：新建后为 2 层且当前层=新层",
              canvas.layers.count == 2 && canvas.activeLayerIndex == 1,
              "count=\(canvas.layers.count) active=\(canvas.activeLayerIndex)")
        let layer0CountBefore = canvas.layers[0].count

        engine.tool = .brush
        canvas.mouseDown(with: ev(.leftMouseDown, NSPoint(x: 500, y: 400)))
        for i in 0..<8 {
            canvas.mouseDragged(with: ev(.leftMouseDragged, NSPoint(x: 500 + CGFloat(i) * 8, y: 400)))
        }
        canvas.mouseUp(with: ev(.leftMouseUp, NSPoint(x: 560, y: 400)))
        check("图层：新笔迹落在当前层", canvas.layers[1].count == 1,
              "L2=\(canvas.layers[1].count)")
        check("图层：其它层不受影响", canvas.layers[0].count == layer0CountBefore,
              "L1=\(canvas.layers[0].count)")

        // 8d. 隐藏当前层 → 可见笔迹数下降
        let visibleBefore = canvas.visibleStrokeCount
        canvas.setLayerVisibility(at: 1, visible: false)
        check("图层：隐藏后不计入可见笔迹",
              canvas.visibleStrokeCount == visibleBefore - 1,
              "before=\(visibleBefore) after=\(canvas.visibleStrokeCount)")
        canvas.setLayerVisibility(at: 1, visible: true)
        check("图层：恢复可见", canvas.visibleStrokeCount == visibleBefore)

        // 8e. 切层不影响另一层
        canvas.selectLayer(0)
        check("图层：切换当前层", canvas.activeLayerIndex == 0)

        // 8f. 删除图层 → 层数减少；撤销可恢复
        canvas.deleteLayer(at: 1)
        check("图层：删除后剩 1 层", canvas.layers.count == 1)
        canvas.undo()
        check("图层：删除可撤销", canvas.layers.count == 2, "count=\(canvas.layers.count)")

        // 8g. 最后一层不可删
        canvas.selectLayer(0)
        canvas.deleteLayer(at: 1)
        canvas.deleteLayer(at: 0)
        check("图层：至少保留一层", canvas.layers.count == 1, "count=\(canvas.layers.count)")

        // 8h. 清屏清所有层
        canvas.addLayer()
        canvas.mouseDown(with: ev(.leftMouseDown, NSPoint(x: 200, y: 200)))
        canvas.mouseDragged(with: ev(.leftMouseDragged, NSPoint(x: 260, y: 240)))
        canvas.mouseUp(with: ev(.leftMouseUp, NSPoint(x: 260, y: 240)))
        canvas.clearAll()
        check("图层：清屏清空全部层", canvas.layers.allSatisfy { $0.strokes.isEmpty })

        // 9. 快照合成（2000x1200 的 2x 底板）
        var strokes: [Stroke] = []
        var s = Stroke(tool: .brush, color: .systemRed, width: 6, start: CGPoint(x: 100, y: 100))
        s.points = (0..<30).map { CGPoint(x: 100 + CGFloat($0) * 10, y: 100 + CGFloat($0) * 4) }
        strokes.append(s)
        let testLayers = [Layer(name: "测试", strokes: strokes)]

        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: 2000, height: 1200, bitsPerComponent: 8,
                            bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.2, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 2000, height: 1200))
        if let base = ctx.makeImage() {
            let out = Snapshotter.composite(base: base, layers: testLayers,
                                            screenSize: CGSize(width: 1000, height: 600))
            check("快照：合成尺寸正确", out?.width == 2000 && out?.height == 1200,
                  "out=\(out?.width ?? -1)x\(out?.height ?? -1)")
            if let out = out, let url = Snapshotter.savePNG(out) {
                check("快照：PNG 落盘", FileManager.default.fileExists(atPath: url.path))
                try? FileManager.default.removeItem(at: url)
            } else {
                check("快照：PNG 落盘", false)
            }
        } else {
            check("快照：合成", false)
        }

        // 10. 曲线平滑器不产生空路径
        check("平滑：单点安全", Stroke.smoothPath([CGPoint(x: 5, y: 5)]).isEmpty == false)
        check("平滑：空输入安全", Stroke.smoothPath([]).isEmpty == true)

        // 11. 压感
        canvas.clearAll()

        // 11a. 宽度映射：压力越高线越粗，0.5 压力≈用户选的基准粗细
        let wLo = InkPressure.widthScale(0.05, tool: .brush)
        let wMid = InkPressure.widthScale(0.5, tool: .brush)
        let wHi = InkPressure.widthScale(0.95, tool: .brush)
        check("压感：宽度随压力递增", wLo < wMid && wMid < wHi,
              String(format: "%.2f / %.2f / %.2f", wLo, wMid, wHi))
        check("压感：中等压力≈基准粗细", abs(wMid - 1) < 0.12, String(format: "%.3f", wMid))
        check("压感：荧光笔变化比画笔收敛",
              InkPressure.widthScale(0.95, tool: .highlighter) - InkPressure.widthScale(0.05, tool: .highlighter)
              < wHi - wLo)

        // 11b. 运笔速度 → 压力：慢写粗、快写细
        engine.pressureMode = .auto
        func scribble(at y: CGFloat, step: CGFloat, dt: TimeInterval, count: Int) -> Stroke? {
            engine.tool = .brush
            var t: TimeInterval = 1000
            canvas.mouseDown(with: evt(.leftMouseDown, NSPoint(x: 60, y: y), t: t))
            for i in 1...count {
                t += dt
                canvas.mouseDragged(with: evt(.leftMouseDragged,
                                              NSPoint(x: 60 + step * CGFloat(i), y: y), t: t))
            }
            t += dt
            canvas.mouseUp(with: evt(.leftMouseUp, NSPoint(x: 60 + step * CGFloat(count), y: y), t: t))
            return canvas.strokes.last
        }

        func avgPressure(_ s: Stroke?) -> CGFloat {
            guard let s = s, !s.pressures.isEmpty else { return -1 }
            let inner = s.pressures.dropLast(3)   // 去掉收锋三点
            guard !inner.isEmpty else { return -1 }
            return inner.reduce(0, +) / CGFloat(inner.count)
        }

        let slow = scribble(at: 460, step: 3, dt: 0.020, count: 40)    // 150 px/s
        let fast = scribble(at: 500, step: 24, dt: 0.008, count: 40)   // 3000 px/s
        let pSlow = avgPressure(slow), pFast = avgPressure(fast)
        check("压感：慢写比快写更用力", pSlow > pFast + 0.10,
              String(format: "slow=%.2f fast=%.2f", pSlow, pFast))
        check("压感：压力数组与点数一致",
              slow.map { $0.pressures.count == $0.points.count } ?? false,
              "p=\(slow?.pressures.count ?? -1) pts=\(slow?.points.count ?? -1)")

        // 11c. 收锋：末点比前段细
        if let pr = slow?.pressures, pr.count > 6 {
            check("压感：收笔收锋", pr[pr.count - 1] < pr[pr.count - 4],
                  String(format: "tail=%.2f/%.2f", pr[pr.count - 1], pr[pr.count - 4]))
        } else {
            check("压感：收笔收锋", false, "no pressures")
        }

        // 位图测绘工具：把手写笔迹画进固定位图，量墨迹包围盒与各列墨量
        let boxW = 440, boxH = 200, boxBPR = boxW * 4
        let boxBuf = UnsafeMutableRawPointer.allocate(byteCount: boxBPR * boxH, alignment: 8)
        defer { boxBuf.deallocate() }

        func scanInk(_ stroke: Stroke) -> (box: CGRect, columns: [Int]) {
            boxBuf.initializeMemory(as: UInt8.self, repeating: 0, count: boxBPR * boxH)
            guard let c = CGContext(data: boxBuf, width: boxW, height: boxH,
                                    bitsPerComponent: 8, bytesPerRow: boxBPR, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return (.null, [])
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            stroke.draw()
            NSGraphicsContext.restoreGraphicsState()

            let p = boxBuf.bindMemory(to: UInt8.self, capacity: boxBPR * boxH)
            var minX = boxW, maxX = -1, minY = boxH, maxY = -1
            var cols = [Int](repeating: 0, count: boxW)
            for y in 0..<boxH {
                for x in 0..<boxW where p[y * boxBPR + x * 4 + 3] > 24 {
                    cols[x] += 1
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
            guard maxX >= minX, maxY >= minY else { return (.null, cols) }
            return (CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1), cols)
        }

        // 11d. 变宽几何：压力递增 → 墨迹确实越来越粗（按像素量，不看内部结构）
        let pts = (0..<40).map { CGPoint(x: 40 + CGFloat($0) * 9, y: 100) }
        let prs = (0..<40).map { 0.1 + 0.9 * CGFloat($0) / 39 }
        var taper = Stroke(tool: .brush, color: .red, width: 8, start: pts[0])
        taper.points = pts
        taper.pressures = prs
        let taperScan = scanInk(taper)
        let thinEnd = taperScan.columns[safe: 50] ?? 0
        let thickEnd = taperScan.columns[safe: 380] ?? 0
        check("压感：落笔越重墨迹越粗", thickEnd > thinEnd + 2,
              "左 \(thinEnd)px → 右 \(thickEnd)px box=\(taperScan.box) c40=\(taperScan.columns[safe: 40] ?? -1) c50=\(taperScan.columns[safe: 50] ?? -1) c100=\(taperScan.columns[safe: 100] ?? -1) c300=\(taperScan.columns[safe: 300] ?? -1) c380=\(taperScan.columns[safe: 380] ?? -1)")
        check("压感：笔迹两端都有墨", thinEnd > 0 && thickEnd > 0)

        // 11e. 单点 / 两点不崩
        check("压感：单点笔迹可构建",
              InkRibbon.build(points: [CGPoint(x: 10, y: 10)], pressures: [0.5],
                              baseWidth: 6, tool: .brush) != nil)
        check("压感：压力缺失按等宽处理",
              InkRibbon.build(points: pts, pressures: [], baseWidth: 6, tool: .brush) != nil)

        // 11i. 向心 Catmull-Rom：疏密不均 + 硬折角不过冲（写汉字的常态）
        let cornerPts: [CGPoint] = [CGPoint(x: 40, y: 40), CGPoint(x: 60, y: 40),
                                    CGPoint(x: 62, y: 60), CGPoint(x: 82, y: 60)]
        if let rb = InkRibbon.build(points: cornerPts,
                                    pressures: [CGFloat](repeating: 0.6, count: cornerPts.count),
                                    baseWidth: 6, tool: .brush) {
            var inputBox = CGRect.null
            for p in cornerPts { inputBox = inputBox.union(CGRect(x: p.x, y: p.y, width: 0, height: 0)) }
            // 轮廓本身包含半线宽，比较时把这部分扣掉
            let halfW = 6 * InkPressure.widthScale(0.6, tool: .brush) / 2
            let box = rb.path.boundingBoxOfPath
            let overshoot = max(inputBox.minY - box.minY, box.maxY - inputBox.maxY,
                                inputBox.minX - box.minX, box.maxX - inputBox.maxX) - halfW
            check("手写：急转弯过冲 < 2.5px（不打结不回勾）", overshoot < 2.5,
                  String(format: "overshoot=%.2f", overshoot))
        } else {
            check("手写：急转弯不过冲", false, "build 失败")
        }

        // 11g. 手写预览：拖动过程中画布上必须已经出现完整笔迹
        // （几何缓存若卡在起笔那一帧，用户会看到"只画出一个点，抬手才出线"）
        func inkExtent(_ v: NSView) -> CGRect {
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds),
                  let data = rep.bitmapData else { return .null }
            v.cacheDisplay(in: v.bounds, to: rep)
            let pw = rep.pixelsWide, ph = rep.pixelsHigh
            let spp = max(1, rep.samplesPerPixel), bpr = rep.bytesPerRow
            var minX = pw, maxX = -1, minY = ph, maxY = -1
            for y in 0..<ph {
                let row = y * bpr
                for x in 0..<pw where data[row + x * spp + (spp - 1)] > 24 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
            guard maxX >= minX, maxY >= minY else { return .null }
            let scale = CGFloat(pw) / max(v.bounds.width, 1)
            return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                          width: CGFloat(maxX - minX + 1) / scale,
                          height: CGFloat(maxY - minY + 1) / scale)
        }

        // 11g-0. 几何缓存必须跟着笔迹一起长（否则手写时只画得出起笔那个点）
        var probe = Stroke(tool: .brush, color: .red, width: 6, start: CGPoint(x: 0, y: 0))
        probe.points = [CGPoint(x: 0, y: 0), CGPoint(x: 4, y: 0)]
        probe.pressures = [0.5, 0.5]
        let staleProbe = RibbonCache.shared.ribbon(for: probe)
        probe.points = (0..<40).map { CGPoint(x: CGFloat($0) * 8, y: 0) }
        probe.pressures = Array(repeating: 0.5, count: 40)
        let grownProbe = RibbonCache.shared.ribbon(for: probe)
        check("缓存：笔迹变长后重算几何",
              (grownProbe?.bounds.width ?? 0) > (staleProbe?.bounds.width ?? 0) * 5,
              String(format: "%.1f → %.1f", staleProbe?.bounds.width ?? 0,
                     grownProbe?.bounds.width ?? 0))

        // 粗细变了也要重算（同一笔改设置后不能被旧几何顶住）
        var wider = probe
        wider.width = 14
        let widerProbe = RibbonCache.shared.ribbon(for: wider)
        check("缓存：粗细变化后重算几何",
              (widerProbe?.bounds.height ?? 0) > (grownProbe?.bounds.height ?? 0) * 1.4,
              String(format: "%.1f → %.1f", grownProbe?.bounds.height ?? 0,
                     widerProbe?.bounds.height ?? 0))

        // 11h. 真实绘制路径（CGContext + 变宽轮廓 + 几何缓存）：
        // 缓存建立后笔迹继续变长，仍必须画全 —— 这是"手写只画出一个点"的直接回归用例
        var live = Stroke(tool: .brush, color: .red, width: 6, start: CGPoint(x: 20, y: 100))
        live.points = [CGPoint(x: 20, y: 100), CGPoint(x: 24, y: 100)]
        live.pressures = [0.6, 0.6]
        let firstFrame = scanInk(live).box          // 起笔那一帧：缓存里只会留下一个小点
        live.points = (0..<40).map { CGPoint(x: 20 + CGFloat($0) * 9, y: 100) }
        live.pressures = Array(repeating: 0.6, count: 40)
        let laterFrame = scanInk(live).box
        check("手写：缓存建立后仍画出完整笔迹", laterFrame.width > 300,
              String(format: "起笔 %.0f → 后来 %.0f", firstFrame.width, laterFrame.width))

        canvas.clearAll()
        engine.tool = .brush
        engine.pressureMode = .auto
        var tt: TimeInterval = 4000
        canvas.mouseDown(with: evt(.leftMouseDown, NSPoint(x: 60, y: 120), t: tt))
        _ = inkExtent(canvas)      // 真实使用时 run loop 会在每次拖动之间画一帧
        for i in 1...40 {
            tt += 0.012
            canvas.mouseDragged(with: evt(.leftMouseDragged,
                                          NSPoint(x: 60 + CGFloat(i) * 8, y: 120), t: tt))
        }
        let during = inkExtent(canvas)
        check("手写：拖动中画布上已有墨迹", during.width > 250,
              String(format: "w=%.0f h=%.0f", during.width, during.height))

        tt += 0.012
        canvas.mouseUp(with: evt(.leftMouseUp, NSPoint(x: 60 + 40 * 8, y: 120), t: tt))
        let after = inkExtent(canvas)
        check("手写：抬手后笔迹完整", after.width > 250,
              String(format: "w=%.0f h=%.0f", after.width, after.height))
        check("手写：拖动中与抬手后长度一致",
              abs(during.width - after.width) < 24,
              String(format: "during=%.0f after=%.0f", during.width, after.width))

        // 11f. 恒定线宽模式不产生压力数据
        engine.pressureMode = .constant
        let flat = scribble(at: 540, step: 6, dt: 0.010, count: 20)
        check("压感：恒定模式无压力数据", flat?.pressures.isEmpty ?? false)
        engine.pressureMode = .auto

        // 11h. 「书写锯齿感」回归：输入抖动不能被放大成边缘毛刺。
        // 做法：同一条细笔弧线（2.5pt，最挑剔的档位、恒定压力以排除压感起伏），
        // 一份干净点、一份加点 ±0.7px 随机噪声，比较「每条列上墨迹顶边」的二次差分均方根。
        // 光滑曲线该值接近 0；折线轮廓或毛刺会明显变大。
        func topEdgeRoughness(_ stroke: Stroke) -> Double {
            boxBuf.initializeMemory(as: UInt8.self, repeating: 0, count: boxBPR * boxH)
            guard let c = CGContext(data: boxBuf, width: boxW, height: boxH,
                                    bitsPerComponent: 8, bytesPerRow: boxBPR, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return .infinity
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            stroke.draw()
            NSGraphicsContext.restoreGraphicsState()

            let p = boxBuf.bindMemory(to: UInt8.self, capacity: boxBPR * boxH)
            var tops: [Int] = []
            for x in 0..<boxW {
                var top = -1
                for y in stride(from: boxH - 1, through: 0, by: -1)
                where p[y * boxBPR + x * 4 + 3] > 24 { top = y }
                if top >= 0 { tops.append(top) }
            }
            guard tops.count > 6 else { return .infinity }
            var acc = 0.0
            for i in 1..<(tops.count - 1) {
                let d = Double(tops[i + 1] - 2 * tops[i] + tops[i - 1])
                acc += d * d
            }
            return (acc / Double(tops.count - 2)).squareRoot()
        }

        let smoothPts = (0..<60).map { i -> CGPoint in
            CGPoint(x: 40 + CGFloat(i) * 6, y: 100 + sin(CGFloat(i) / 14) * 22)
        }
        func thinStroke(_ pts: [CGPoint]) -> Stroke {
            var st = Stroke(tool: .brush, color: .white, width: 2.5, start: pts[0])
            st.points = pts
            st.pressures = Array(repeating: 0.5, count: pts.count)
            return st
        }
        srand48(20261126)
        let jitteredPts = smoothPts.map {
            CGPoint(x: $0.x + (drand48() - 0.5) * 1.4,
                    y: $0.y + (drand48() - 0.5) * 1.4)
        }
        let cleanRough = topEdgeRoughness(thinStroke(smoothPts))
        let noisyRough = topEdgeRoughness(thinStroke(jitteredPts))
        check("手写：输入抖动不被放大成毛刺", noisyRough < cleanRough * 1.8 + 1.5,
              String(format: "clean=%.2f noisy=%.2f", cleanRough, noisyRough))
        check("手写：细笔轮廓本身足够光滑", cleanRough < 2.0,
              String(format: "rough=%.2f", cleanRough))

        // 12. 渲染性能：200 笔 × 150 点，一帧重绘的可接受上限
        let perfStrokes: [Stroke] = (0..<200).map { k in
            var st = Stroke(tool: .brush, color: .systemRed, width: 6,
                            start: CGPoint(x: 20, y: CGFloat(k % 20) * 48 + 20))
            st.points = (0..<150).map { i in
                CGPoint(x: 20 + CGFloat(i) * 10,
                        y: CGFloat(k % 20) * 48 + 20 + sin(CGFloat(i + k) / 8) * 10)
            }
            st.pressures = (0..<150).map { i in 0.2 + 0.8 * abs(sin(CGFloat(i + k) / 12)) }
            return st
        }

        let perfCtx = CGContext(data: nil, width: 1600, height: 1000, bitsPerComponent: 8,
                                bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

        func cost(_ list: [Stroke]) -> Double {
            let t = ProcessInfo.processInfo.systemUptime
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: perfCtx, flipped: false)
            for st in list { st.draw() }
            NSGraphicsContext.restoreGraphicsState()
            return (ProcessInfo.processInfo.systemUptime - t) * 1000
        }

        _ = cost(perfStrokes)                        // 预热：把几何缓存建起来
        let warm = cost(perfStrokes)                 // 200 笔满屏
        let typical = cost(Array(perfStrokes.prefix(50)))   // 课堂常见密度

        let flatStrokes = perfStrokes.map { s -> Stroke in var c = s; c.pressures = []; return c }
        _ = cost(flatStrokes)
        let flatMs = cost(flatStrokes)

        log.append(String(format: "      50 笔 %.1fms ／ 200 笔 %.1fms（等宽对照 %.1fms）",
                          typical, warm, flatMs))
        check("性能：50 笔重绘 < 15ms", typical < 15, String(format: "%.1fms", typical))
        check("性能：压感开销不超过等宽 1.6 倍", warm < flatMs * 1.6,
              String(format: "%.1f vs %.1f", warm, flatMs))
        check("性能：200 笔满屏仍能交互（< 60ms）", warm < 60, String(format: "%.1fms", warm))

        // 13. 板书库：入库 / 排序 / 编号 / 缩略图 / PDF / 持久化 / 自愈
        let lib = ShotLibrary.shared
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("screenink-lib-\(UUID().uuidString)", isDirectory: true)
        lib.useDirectory(tmpDir)

        func boardImage(_ w: Int, _ h: Int, _ color: NSColor) -> CGImage? {
            guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.setFillColor(color.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
            c.fill(CGRect(x: 40, y: h - 120, width: w - 240, height: 40))
            return c.makeImage()
        }

        let b1 = boardImage(1600, 1000, .systemBlue)
        let b2 = boardImage(1600, 1000, .systemGreen)
        let b3 = boardImage(1200, 800, .systemOrange)

        let sh1 = b1.flatMap { lib.add(image: $0, pointSize: CGSize(width: 800, height: 500)) }
        let sh2 = b2.flatMap { lib.add(image: $0, pointSize: CGSize(width: 800, height: 500)) }
        let sh3 = b3.flatMap { lib.add(image: $0, pointSize: CGSize(width: 600, height: 400)) }

        if let sh1 = sh1, let sh2 = sh2, let sh3 = sh3 {
            check("板书库：入库 3 张", lib.count == 3, "count=\(lib.count)")
            check("板书库：新→旧排序", lib.shots.first?.id == sh3.id)
            check("板书库：编号从旧到新",
                  lib.sequence(of: sh1) == 1 && lib.sequence(of: sh3) == 3,
                  "s1=\(lib.sequence(of: sh1)) s3=\(lib.sequence(of: sh3))")
            check("板书库：索引落盘",
                  FileManager.default.fileExists(atPath: lib.directory
                    .appendingPathComponent("index.json").path))

            let full = lib.image(for: sh1)
            check("板书库：原图可读", full != nil)
            if let th = lib.thumbnail(for: sh1, maxPixel: 200) {
                check("板书库：缩略图已降采样",
                      th.size.width <= 220 && th.size.width < (full?.size.width ?? 0),
                      "thumb=\(Int(th.size.width)) full=\(Int(full?.size.width ?? 0))")
            } else {
                check("板书库：缩略图已降采样", false, "nil")
            }

            let pdfURL = tmpDir.appendingPathComponent("out.pdf")
            check("板书库：导出 PDF", lib.exportPDF(lib.shots, to: pdfURL))
            check("板书库：PDF 页数=张数",
                  CGPDFDocument(pdfURL as CFURL)?.numberOfPages == 3,
                  "pages=\(CGPDFDocument(pdfURL as CFURL)?.numberOfPages ?? -1)")

            lib.reload()
            check("板书库：重载后仍在", lib.count == 3, "count=\(lib.count)")

            lib.delete(sh2)
            check("板书库：删除后 2 张", lib.count == 2)
            check("板书库：文件已删",
                  !FileManager.default.fileExists(atPath: lib.url(for: sh2).path))
            lib.reload()
            check("板书库：删除已持久化", lib.count == 2, "count=\(lib.count)")

            try? FileManager.default.removeItem(at: lib.url(for: sh1))
            lib.reload()
            check("板书库：缺文件自动剔除", lib.count == 1, "count=\(lib.count)")

            // 冷启动后再入库，不能把旧索引覆盖成"只有这一张"
            let dir2 = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("screenink-lib2-\(UUID().uuidString)", isDirectory: true)
            lib.useDirectory(dir2)
            if let x1 = b1, let x2 = b2, let x3 = b3 {
                _ = lib.add(image: x1, pointSize: CGSize(width: 800, height: 500))
                _ = lib.add(image: x2, pointSize: CGSize(width: 800, height: 500))
                lib.useDirectory(dir2)       // 模拟下次启动：didLoad 归零
                _ = lib.add(image: x3, pointSize: CGSize(width: 600, height: 400))
                check("板书库：冷启动再加不覆盖旧索引", lib.count == 3, "count=\(lib.count)")
            }
            try? FileManager.default.removeItem(at: dir2)
        } else {
            check("板书库：入库 3 张", false, "add 失败")
        }

        try? FileManager.default.removeItem(at: tmpDir)
        lib.useDirectory(ShotLibrary.defaultDirectory())

        log.append("")
        log.append("RESULT passed=\(passed) failed=\(failed)")
        let text = log.joined(separator: "\n")
        try? text.write(toFile: "/tmp/screenink_selftest.txt", atomically: true, encoding: .utf8)
        print(text)
        NSApp.terminate(nil)
    }
}
