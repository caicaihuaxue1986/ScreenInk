import AppKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - 一张板书

struct Shot: Codable, Equatable {
    var id: UUID
    var createdAt: Date
    var fileName: String
    var pixelWidth: Int
    var pixelHeight: Int
    var pointWidth: Double
    var pointHeight: Double

    var pixelSizeText: String { "\(pixelWidth) × \(pixelHeight)" }

    var timeText: String { Shot.hmFormatter.string(from: createdAt) }

    var dayKey: String { Shot.dayFormatter.string(from: createdAt) }

    var dayTitle: String {
        let cal = Calendar.current
        if cal.isDateInToday(createdAt) { return "今天" }
        if cal.isDateInYesterday(createdAt) { return "昨天" }
        return Shot.dayTitleFormatter.string(from: createdAt)
    }

    /// "11月26日 21:47"
    var fullText: String { "\(dayTitle) \(timeText)" }

    private static let hmFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let dayTitleFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        return f
    }()
}

// MARK: - 板书库（磁盘 + 索引 + 缩略图）

final class ShotLibrary {

    static let shared = ShotLibrary()

    static let didChange = Notification.Name("inkShotsChanged")

    /// 新→旧
    private(set) var shots: [Shot] = []
    private(set) var directory: URL

    private let thumbs: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 240
        return c
    }()

    private let fullImages: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 6
        c.totalCostLimit = 320 * 1024 * 1024
        return c
    }()

    private var didLoad = false

    private init() {
        directory = ShotLibrary.defaultDirectory()
    }

    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("ScreenInk", isDirectory: true)
            .appendingPathComponent("Library", isDirectory: true)
    }

    /// 自测用：切到临时目录，避免污染真实板书库
    func useDirectory(_ url: URL) {
        directory = url
        shots = []
        thumbs.removeAllObjects()
        fullImages.removeAllObjects()
        didLoad = false
    }

    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    // MARK: 读写索引

    private struct IndexFile: Codable {
        var version: Int
        var shots: [Shot]
    }

    func ensureLoaded() {
        if !didLoad { reload() }
    }

    func reload() {
        ensureDirectory()

        if let data = try? Data(contentsOf: indexURL),
           let file = try? JSONDecoder().decode(IndexFile.self, from: data) {
            // 文件被手动删掉的不再展示
            shots = file.shots.filter { FileManager.default.fileExists(atPath: url(for: $0).path) }
        } else {
            shots = []
        }
        shots.sort { $0.createdAt > $1.createdAt }
        importOrphans()
        didLoad = true
        postChange()
    }

    /// 目录里存在但没登记的 PNG（手动拷进来 / 索引丢了）自动收编
    private func importOrphans() {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.creationDateKey]) else { return }

        let known = Set(shots.map { $0.fileName })
        var added = false

        for f in files where f.pathExtension.lowercased() == "png" {
            guard !known.contains(f.lastPathComponent) else { continue }
            guard let src = CGImageSourceCreateWithURL(f as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { continue }
            let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
            let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
            guard w > 0, h > 0 else { continue }
            let date = (try? f.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            shots.append(Shot(id: UUID(), createdAt: date, fileName: f.lastPathComponent,
                              pixelWidth: w, pixelHeight: h,
                              pointWidth: Double(w) / 2, pointHeight: Double(h) / 2))
            added = true
        }

        if added {
            shots.sort { $0.createdAt > $1.createdAt }
            saveIndex()
        }
    }

    private func saveIndex() {
        ensureDirectory()
        let file = IndexFile(version: 1, shots: shots)
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    private func postChange() {
        NotificationCenter.default.post(name: ShotLibrary.didChange, object: nil)
    }

    private func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: 新增

    private static let fileStamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    /// 同步入库（自测 / 小图）
    @discardableResult
    func add(image: CGImage, pointSize: CGSize, createdAt: Date = Date()) -> Shot? {
        ensureLoaded()          // 必须先读盘，否则会把旧索引覆盖成"只有这一张"
        ensureDirectory()
        let now = createdAt
        let id = UUID()
        let name = "\(ShotLibrary.fileStamp.string(from: now))-\(id.uuidString.prefix(6)).png"
        let url = directory.appendingPathComponent(name)
        guard ShotLibrary.writePNG(image, to: url) else { return nil }

        let shot = Shot(id: id, createdAt: now, fileName: name,
                        pixelWidth: image.width, pixelHeight: image.height,
                        pointWidth: Double(pointSize.width), pointHeight: Double(pointSize.height))
        shots.append(shot)
        shots.sort { $0.createdAt > $1.createdAt }
        saveIndex()
        postChange()
        return shot
    }

    /// 异步入库：PNG 编码（4K 图几百毫秒）放到后台，别卡住批注
    func addAsync(image: CGImage, pointSize: CGSize, completion: @escaping (Shot?) -> Void) {
        ensureLoaded()          // 必须先读盘，否则会把旧索引覆盖成"只有这一张"
        ensureDirectory()
        let now = Date()
        let id = UUID()
        let name = "\(ShotLibrary.fileStamp.string(from: now))-\(id.uuidString.prefix(6)).png"
        let url = directory.appendingPathComponent(name)

        DispatchQueue.global(qos: .userInitiated).async {
            let ok = ShotLibrary.writePNG(image, to: url)
            DispatchQueue.main.async {
                guard ok else { completion(nil); return }
                let shot = Shot(id: id, createdAt: now, fileName: name,
                                pixelWidth: image.width, pixelHeight: image.height,
                                pointWidth: Double(pointSize.width),
                                pointHeight: Double(pointSize.height))
                self.shots.append(shot)
                self.shots.sort { $0.createdAt > $1.createdAt }
                self.saveIndex()
                self.postChange()
                completion(shot)
            }
        }
    }

    private static func writePNG(_ image: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL,
                                                        UTType.png.identifier as CFString,
                                                        1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }

    // MARK: 删除

    func delete(_ shot: Shot) {
        ensureLoaded()
        if let i = shots.firstIndex(where: { $0.id == shot.id }) {
            shots.remove(at: i)
        }
        try? FileManager.default.removeItem(at: url(for: shot))
        thumbs.removeAllObjects()
        fullImages.removeAllObjects()
        saveIndex()
        postChange()
    }

    // MARK: 取图

    func url(for shot: Shot) -> URL {
        directory.appendingPathComponent(shot.fileName)
    }

    /// 原图（用于复制 / 导出 / 大图预览）
    func image(for shot: Shot) -> NSImage? {
        let key = "full-\(shot.id.uuidString)" as NSString
        if let hit = fullImages.object(forKey: key) { return hit }
        guard let src = CGImageSourceCreateWithURL(url(for: shot) as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        fullImages.setObject(img, forKey: key, cost: cg.width * cg.height * 4)
        return img
    }

    /// 缩略图：用 ImageIO 降采样，不把整张 4K 图读进内存
    func thumbnail(for shot: Shot, maxPixel: CGFloat) -> NSImage? {
        let px = Int(max(64, maxPixel))
        let key = "\(shot.id.uuidString)-\(px)" as NSString
        if let hit = thumbs.object(forKey: key) { return hit }

        guard let src = CGImageSourceCreateWithURL(url(for: shot) as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: px
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        thumbs.setObject(img, forKey: key)
        return img
    }

    // MARK: 统计

    var count: Int { shots.count }

    var totalBytes: Int64 {
        shots.reduce(Int64(0)) { sum, shot in
            let attrs = try? FileManager.default.attributesOfItem(atPath: url(for: shot).path)
            return sum + ((attrs?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }

    /// 从旧到新的编号（第 1 张是最早的）
    func sequence(of shot: Shot) -> Int {
        guard let i = shots.firstIndex(where: { $0.id == shot.id }) else { return 0 }
        return shots.count - i
    }

    // MARK: 导出 PDF

    /// A4 横向，一页一张，等比缩放居中，底部带序号与时间
    func exportPDF(_ list: [Shot], to url: URL) -> Bool {
        guard !list.isEmpty else { return false }
        var mediaBox = CGRect(x: 0, y: 0, width: 842, height: 595)   // A4 横向（pt）
        guard let ctx = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else { return false }

        for (i, shot) in list.enumerated() {
            guard let img = image(for: shot),
                  let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }

            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(mediaBox)

            let content = CGRect(x: mediaBox.minX + 28, y: mediaBox.minY + 44,
                                 width: mediaBox.width - 56, height: mediaBox.height - 68)
            let src = CGSize(width: CGFloat(cg.width), height: CGFloat(cg.height))
            let scale = min(content.width / max(src.width, 1), content.height / max(src.height, 1))
            let drawSize = CGSize(width: src.width * scale, height: src.height * scale)
            let rect = CGRect(x: content.midX - drawSize.width / 2,
                              y: content.midY - drawSize.height / 2,
                              width: drawSize.width, height: drawSize.height)
            ctx.draw(cg, in: rect)

            // 边框，白底上区分画布边界
            ctx.setStrokeColor(CGColor(red: 0.85, green: 0.85, blue: 0.87, alpha: 1))
            ctx.setLineWidth(0.6)
            ctx.stroke(rect)

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            let caption = "第 \(i + 1) / \(list.count) 张  ·  \(shot.fullText)  ·  \(shot.pixelSizeText) px"
            (caption as NSString).draw(at: NSPoint(x: 28, y: 18), withAttributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .regular),
                .foregroundColor: NSColor(white: 0.45, alpha: 1)
            ])
            NSGraphicsContext.restoreGraphicsState()

            ctx.endPDFPage()
        }
        ctx.closePDF()
        return true
    }

    /// 默认导出文件名
    func pdfFileName() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        return "幕笔板书-\(f.string(from: Date())).pdf"
    }
}
