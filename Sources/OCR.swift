import AppKit
import PDFKit
import CryptoKit

/// Text recognition for scanned pages, done by an external plugin. The result
/// only becomes an invisible text layer on the undisplayed `geometry` copy, so
/// selecting, searching and highlighting work and the PDF itself is not changed.
enum OCR {
    struct Line: Codable { var text: String; var quad: [[CGFloat]] } // page space: TL, TR, BR, BL

    private static var support: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PDF Annotator", isDirectory: true)
    }
    static var plugin: URL { support.appendingPathComponent("Plugins/OCR/run") }
    static var installed: Bool { FileManager.default.isExecutableFile(atPath: plugin.path) }
    private static var cache: URL { support.appendingPathComponent("ocr", isDirectory: true) }
    static var hasCache: Bool { FileManager.default.fileExists(atPath: cache.path) }

    static func needsText(_ page: PDFPage) -> Bool {
        ShapeText.readable(page.string ?? "").isEmpty
    }

    /// The page as shown (rotation applied, annotations left out).
    static func render(_ page: PDFPage, scale: CGFloat) -> CGContext? {
        var size = page.bounds(for: .cropBox).size
        if page.rotation % 180 != 0 { size = NSSize(width: size.height, height: size.width) }
        guard let c = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        c.setFillColor(.white)
        c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        c.scaleBy(x: scale, y: scale)
        let shown = page.displaysAnnotations
        page.displaysAnnotations = false
        page.draw(with: .cropBox, to: c)
        page.displaysAnnotations = shown
        return c
    }

    /// Identifies a page by what it looks like, so it survives saving and renaming.
    private static func key(_ page: PDFPage) -> URL? {
        // Unrotated: turning a page must not lose its recognized text.
        let rotation = page.rotation
        page.rotation = 0
        defer { page.rotation = rotation }
        guard let c = render(page, scale: 0.5), let data = c.data else { return nil }
        var hash = SHA256()
        hash.update(bufferPointer: UnsafeRawBufferPointer(start: data, count: c.bytesPerRow * c.height))
        hash.update(data: Data("\(page.bounds(for: .cropBox))".utf8))
        return cache.appendingPathComponent(hash.finalize().map { String(format: "%02x", $0) }.joined() + ".json")
    }

    static func cached(_ page: PDFPage) -> [Line]? {
        guard let url = key(page), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([Line].self, from: data)
    }

    static func store(_ lines: [Line], for page: PDFPage) {
        guard let url = key(page), let data = try? JSONEncoder().encode(lines) else { return }
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    /// An empty page of the same shape with the recognized lines as invisible text.
    static func textPage(_ lines: [Line], like page: PDFPage) -> PDFDocument? {
        let data = NSMutableData()
        var box = page.bounds(for: .mediaBox)
        guard let consumer = CGDataConsumer(data: data), let c = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        c.beginPDFPage(nil)
        c.setTextDrawingMode(.invisible)
        for line in lines where line.quad.count == 4 && !line.text.isEmpty {
            let p = line.quad.map { CGPoint(x: $0[0], y: $0[1]) }
            let across = hypot(p[1].x - p[0].x, p[1].y - p[0].y), down = hypot(p[0].x - p[3].x, p[0].y - p[3].y)
            guard across > 1, down > 1 else { continue }
            // A tall box with several characters is vertical writing.
            let vertical = down > across * 1.5 && line.text.count > 1
            let width = vertical ? down : across, height = vertical ? across : down
            let start = vertical ? p[0] : p[3], end = vertical ? p[3] : p[2]
            let above = vertical ? p[1] : p[0]
            let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, height * 0.82, nil)
            let text = CTLineCreateWithAttributedString(NSAttributedString(string: line.text, attributes: [.font: font]))
            let natural = CTLineGetTypographicBounds(text, nil, nil, nil)
            guard natural > 0 else { continue }
            c.saveGState()
            // The baseline sits a little above the bottom edge.
            c.translateBy(x: start.x + (above.x - start.x) * 0.2, y: start.y + (above.y - start.y) * 0.2)
            c.rotate(by: atan2(end.y - start.y, end.x - start.x))
            c.scaleBy(x: width / natural, y: 1)
            c.textPosition = .zero
            CTLineDraw(text, c)
            c.restoreGState()
        }
        c.endPDFPage()
        c.closePDF()
        guard let document = PDFDocument(data: data as Data), let copy = document.page(at: 0) else { return nil }
        copy.setBounds(page.bounds(for: .cropBox), for: .cropBox)
        copy.rotation = page.rotation
        return document
    }

    /// One run of the plugin over several pages.
    final class Job {
        private let process = Process()
        private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ocr-\(UUID().uuidString)")
        private(set) var cancelled = false

        func cancel() {
            cancelled = true
            if process.isRunning { process.terminate() }
        }

        /// `found` and `done` are called on the main thread; `done` gets the
        /// plugin's last error lines if it failed.
        func start(_ pages: [(index: Int, page: PDFPage)], found: @escaping (Int, [Line]) -> Void,
                   done: @escaping (String?) -> Void) {
            var images: [String: (index: Int, scale: CGFloat, height: CGFloat, toPage: CGAffineTransform)] = [:]
            var order: [String] = []
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for (index, page) in pages {
                    let scale: CGFloat = 2.5
                    let path = folder.appendingPathComponent("page\(index).png")
                    guard let c = OCR.render(page, scale: scale), let image = c.makeImage(),
                          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { continue }
                    try png.write(to: path)
                    images[path.path] = (index, scale, CGFloat(c.height), page.transform(for: .cropBox).inverted())
                    order.append(path.path)
                }
                let output = Pipe(), errors = folder.appendingPathComponent("errors.txt")
                FileManager.default.createFile(atPath: errors.path, contents: nil)
                process.executableURL = OCR.plugin
                process.arguments = order
                process.standardOutput = output
                process.standardError = try FileHandle(forWritingTo: errors)
                try process.run()
                DispatchQueue.global(qos: .userInitiated).async { [self] in
                    var buffer = Data()
                    while true {
                        let chunk = output.fileHandleForReading.availableData
                        if chunk.isEmpty { break }
                        buffer.append(chunk)
                        while let end = buffer.firstIndex(of: 10) {
                            let line = buffer[buffer.startIndex..<end]
                            buffer.removeSubrange(buffer.startIndex...end)
                            struct Result: Decodable { var image: String; var lines: [Line] }
                            guard let result = try? JSONDecoder().decode(Result.self, from: line),
                                  let info = images[result.image] else { continue }
                            let lines = result.lines.map { l in
                                Line(text: l.text, quad: l.quad.map { q in
                                    let p = CGPoint(x: q[0] / info.scale, y: (info.height - q[1]) / info.scale).applying(info.toPage)
                                    return [p.x, p.y]
                                })
                            }
                            DispatchQueue.main.async { if !self.cancelled { found(info.index, lines) } }
                        }
                    }
                    process.waitUntilExit()
                    let log = (try? String(contentsOf: errors, encoding: .utf8)) ?? ""
                    let failure = process.terminationStatus == 0 ? nil : log.split(separator: "\n").suffix(4).joined(separator: "\n")
                    try? FileManager.default.removeItem(at: folder)
                    DispatchQueue.main.async { done(self.cancelled ? nil : failure) }
                }
            } catch {
                try? FileManager.default.removeItem(at: folder)
                done(error.localizedDescription)
            }
        }
    }
}
