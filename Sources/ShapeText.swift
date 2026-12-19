import AppKit
import PDFKit

/// The fallback where no text was recognized: character-sized blobs of ink,
/// found on the page image, stand in for characters so that they can be
/// selected and highlighted like text.
enum ShapeText {
    static let glyph = "□"
    /// Removes the stand-ins, leaving only real text.
    static func readable(_ s: String) -> String {
        s.replacingOccurrences(of: glyph, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One line per character cell, in page space, reading order.
    static func glyphs(on page: PDFPage) -> [OCR.Line] {
        let scale: CGFloat = 2
        guard let c = OCR.render(page, scale: scale), let data = c.data else { return [] }
        let w = c.width, h = c.height, row = c.bytesPerRow
        let px = data.bindMemory(to: UInt8.self, capacity: row * h)
        var sum = 0
        for y in stride(from: 0, to: h, by: 4) { for x in stride(from: 0, to: w, by: 4) { sum += Int(px[y * row + x * 4 + 1]) } }
        let limit = min(170, sum / max(1, (w / 4) * (h / 4)) * 3 / 4)
        var ink = [Bool](repeating: false, count: w * h)
        for y in 0..<h { for x in 0..<w where Int(px[y * row + x * 4 + 1]) < limit { ink[y * w + x] = true } }

        // Table rules and frames are long straight runs; characters are not.
        let long = Int(40 * scale)
        var rules: [Int] = []
        func clear(_ count: Int, _ length: Int, _ index: (Int, Int) -> Int) {
            for i in 0..<count {
                var start = 0
                for j in 0...length {
                    if j < length && ink[index(i, j)] { continue }
                    if j - start > long { for k in start..<j { rules.append(index(i, k)) } }
                    start = j + 1
                }
            }
        }
        clear(h, w) { $0 * w + $1 }
        clear(w, h) { $1 * w + $0 }
        rules.forEach { ink[$0] = false }

        var boxes: [CGRect] = [], stack: [Int] = []
        let biggest = 60 * scale
        for start in 0..<ink.count where ink[start] {
            var minX = w, maxX = 0, minY = h, maxY = 0, area = 0
            ink[start] = false
            stack.append(start)
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                area += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                for dy in -1...1 { for dx in -1...1 {
                    let nx = x + dx, ny = y + dy
                    if nx >= 0 && nx < w && ny >= 0 && ny < h && ink[ny * w + nx] { ink[ny * w + nx] = false; stack.append(ny * w + nx) }
                } }
            }
            let box = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
            if area >= 6 && box.width <= biggest && box.height <= biggest { boxes.append(box) }
        }
        guard !boxes.isEmpty, boxes.count < 20_000 else { return [] }
        // Anything much taller than the usual character is a smudge or a picture,
        // and as a "line" it would swallow the rows around it.
        let heights = boxes.map(\.height).filter { $0 >= 5 * scale }.sorted()
        guard !heights.isEmpty else { return [] }
        let tallest = heights[heights.count * 3 / 4] * 1.7
        boxes.removeAll { $0.height > tallest }

        // Group into lines: components that share most of their height.
        var lines: [(band: CGRect, parts: [CGRect])] = []
        for box in boxes.sorted(by: { $0.height > $1.height }) {
            if let i = lines.firstIndex(where: { line in
                let shared = min(box.maxY, line.band.maxY) - max(box.minY, line.band.minY)
                return shared > 0.5 * min(box.height, line.band.height)
            }) { lines[i].parts.append(box) } else { lines.append((box, [box])) }
        }

        let back = page.transform(for: .cropBox).inverted()
        func quad(_ r: CGRect) -> [[CGFloat]] {
            [(r.minX, r.minY), (r.maxX, r.minY), (r.maxX, r.maxY), (r.minX, r.maxY)].map { x, y in
                let p = CGPoint(x: x / scale, y: (CGFloat(h) - y) / scale).applying(back)
                return [p.x, p.y]
            }
        }
        var out: [OCR.Line] = []
        for line in lines.sorted(by: { $0.band.midY < $1.band.midY }) {
            let height = line.band.height
            guard height >= 5 * scale else { continue }
            var cell: CGRect?
            func emit() {
                guard let r = cell else { return }
                out.append(OCR.Line(text: glyph, quad: quad(CGRect(x: r.minX, y: line.band.minY, width: max(r.width, 2), height: height))))
            }
            for part in line.parts.sorted(by: { $0.minX < $1.minX }) {
                // Strokes of one character overlap or nearly touch and stay
                // within a square.
                if let r = cell, part.minX <= r.maxX || (part.minX - r.maxX < 0.1 * height && r.union(part).width <= 1.1 * height) {
                    cell = r.union(part)
                } else {
                    emit()
                    cell = part
                }
            }
            emit()
        }
        return out
    }
}
