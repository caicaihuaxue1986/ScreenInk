import AppKit
import ScreenCaptureKit
import CoreGraphics

enum Snapshotter {

    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return (screen.deviceDescription[key] as? NSNumber)?.uint32Value
    }

    /// 截取某块屏幕（排除本 App 自己的窗口，避免把工具栏/批注层拍进去）
    static func capture(screen: NSScreen, completion: @escaping (CGImage?) -> Void) {
        guard let targetID = displayID(of: screen) else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        let myPID = ProcessInfo.processInfo.processIdentifier

        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false,
                                                                                 onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == targetID }) else {
                    await MainActor.run { completion(nil) }
                    return
                }
                let mine = content.windows.filter { $0.owningApplication?.processID == myPID }
                let filter = SCContentFilter(display: display, excludingWindows: mine)
                let cfg = SCStreamConfiguration()
                let scale = screen.backingScaleFactor
                cfg.width = Int(screen.frame.width * scale)
                cfg.height = Int(screen.frame.height * scale)
                cfg.showsCursor = false
                cfg.capturesAudio = false

                let image = try await SCScreenshotManager.captureImage(contentFilter: filter,
                                                                       configuration: cfg)
                await MainActor.run { completion(image) }
            } catch {
                NSLog("ScreenInk capture failed: \(error.localizedDescription)")
                await MainActor.run { completion(nil) }
            }
        }
    }

    /// 把批注绘制到截图上
    static func composite(base: CGImage, layers: [Layer], screenSize: CGSize) -> CGImage? {
        let w = base.width
        let h = base.height
        guard w > 0, h > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: w, height: h))

        let scale = screenSize.width > 0 ? CGFloat(w) / screenSize.width : 1
        ctx.scaleBy(x: scale, y: scale)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for layer in layers where layer.isVisible {
            for s in layer.strokes { s.draw() }
        }
        NSGraphicsContext.restoreGraphicsState()

        return ctx.makeImage()
    }

    static func savePNG(_ image: CGImage) -> URL? {
        guard let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else {
            return nil
        }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let name = "幕笔-\(fmt.string(from: Date())).png"
        let url = desktop.appendingPathComponent(name)
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]) else { return nil }
        do {
            try data.write(to: url)
            return url
        } catch {
            NSLog("ScreenInk save failed: \(error)")
            return nil
        }
    }

    static func copyToPasteboard(_ image: CGImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([NSImage(cgImage: image, size: .zero)])
    }
}

// MARK: - 保存提示（右下角缩略图）

final class Toast {
    private static var current: NSPanel?

    static func show(text: String, image: CGImage?, on screen: NSScreen) {
        current?.orderOut(nil)

        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: image == nil ? 56 : 132),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 3)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true

        let bg = NSVisualEffectView(frame: panel.contentView?.bounds ?? .zero)
        bg.material = .hudWindow
        bg.blendingMode = .behindWindow
        bg.state = .active
        bg.autoresizingMask = [.width, .height]
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 12
        bg.layer?.masksToBounds = true
        bg.layer?.borderWidth = 1
        bg.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor

        var top: CGFloat = 12
        if let cg = image {
            let thumbH: CGFloat = 84
            let thumbW = CGFloat(panel.frame.width - 24)
            let iv = NSImageView(frame: NSRect(x: 12, y: panel.frame.height - thumbH - 40,
                                               width: thumbW, height: thumbH))
            iv.image = NSImage(cgImage: cg, size: .zero)
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.autoresizingMask = [.minYMargin]
            bg.addSubview(iv)
            top = 0
        }
        _ = top

        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.frame = NSRect(x: 10, y: 12, width: panel.frame.width - 20, height: 18)
        label.autoresizingMask = [.width, .maxYMargin]
        bg.addSubview(label)

        panel.contentView = bg
        if let s = screen as NSScreen? {
            let vf = s.visibleFrame
            panel.setFrameOrigin(NSPoint(x: vf.maxX - panel.frame.width - 24, y: vf.minY + 24))
        }
        panel.orderFrontRegardless()
        panel.alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1
        }
        current = panel

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            guard current === panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                panel.animator().alphaValue = 0
            }, completionHandler: {
                panel.orderOut(nil)
            })
        }
    }
}
