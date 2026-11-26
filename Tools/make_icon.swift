import AppKit

// 生成 1024 基准设计稿并按尺寸逐张渲染，最后交给 iconutil 打包

func design() {
    let inset: CGFloat = 60
    let rect = CGRect(x: inset, y: inset, width: 1024 - inset * 2, height: 1024 - inset * 2)
    let bg = NSBezierPath(roundedRect: rect, xRadius: 210, yRadius: 210)

    let grad = NSGradient(colors: [
        NSColor(srgbRed: 0.16, green: 0.21, blue: 0.33, alpha: 1),
        NSColor(srgbRed: 0.07, green: 0.09, blue: 0.15, alpha: 1)
    ])!
    grad.draw(in: bg, angle: -90)

    // 荧光笔底色带
    NSGraphicsContext.saveGraphicsState()
    bg.addClip()
    let band = NSBezierPath(roundedRect: CGRect(x: 190, y: 300, width: 640, height: 120),
                            xRadius: 60, yRadius: 60)
    NSColor(srgbRed: 0.99, green: 0.80, blue: 0.20, alpha: 0.55).setFill()
    band.fill()
    NSGraphicsContext.restoreGraphicsState()

    // 红色批注曲线
    let curve = NSBezierPath()
    curve.move(to: CGPoint(x: 190, y: 560))
    curve.curve(to: CGPoint(x: 512, y: 640),
                controlPoint1: CGPoint(x: 320, y: 700),
                controlPoint2: CGPoint(x: 400, y: 520))
    curve.curve(to: CGPoint(x: 830, y: 700),
                controlPoint1: CGPoint(x: 630, y: 760),
                controlPoint2: CGPoint(x: 720, y: 620))
    curve.lineWidth = 62
    curve.lineCapStyle = .round
    NSColor(srgbRed: 0.95, green: 0.28, blue: 0.25, alpha: 1).setStroke()
    curve.stroke()

    // 白色箭头
    let arrow = NSBezierPath()
    arrow.move(to: CGPoint(x: 470, y: 470))
    arrow.line(to: CGPoint(x: 700, y: 400))
    arrow.lineWidth = 46
    arrow.lineCapStyle = .round
    NSColor.white.withAlphaComponent(0.95).setStroke()
    arrow.stroke()

    let head = NSBezierPath()
    head.move(to: CGPoint(x: 745, y: 388))
    head.line(to: CGPoint(x: 640, y: 360))
    head.line(to: CGPoint(x: 690, y: 470))
    head.close()
    NSColor.white.withAlphaComponent(0.95).setFill()
    head.fill()
}

func render(size: Int) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0),
          let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let k = CGFloat(size) / 1024.0
    ctx.cgContext.scaleBy(x: k, y: k)
    design()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: outDir)
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024)
]
for (name, size) in specs {
    guard let data = render(size: size) else { continue }
    try? data.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}
print("iconset written to \(outDir)")
