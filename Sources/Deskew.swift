import AppKit
import PDFKit

/// Straightens a crooked scan: finds the tilt of the text lines and redraws the
/// page turned back by that angle. Vector content and text stay as they are.
enum Deskew {
    /// Tilt of the page as shown, in degrees counterclockwise; nil if it is
    /// straight already or has nothing to measure.
    static func angle(of page: PDFPage) -> CGFloat? {
        let width = page.rotation % 180 == 0 ? page.bounds(for: .cropBox).width : page.bounds(for: .cropBox).height
        guard width > 0, let c = OCR.render(page, scale: 900 / width), let data = c.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: c.bytesPerRow * c.height)
        var sum = 0
        for y in stride(from: 0, to: c.height, by: 4) {
            for x in stride(from: 0, to: c.width, by: 4) { sum += Int(pixels[y * c.bytesPerRow + x * 4 + 1]) }
        }
        // Darker than the paper, which may be grey in a scan.
        let limit = min(170, sum / max(1, (c.width / 4) * (c.height / 4)) * 3 / 4)
        var ink: [(Double, Double)] = []
        for y in 0..<c.height {
            for x in 0..<c.width where Int(pixels[y * c.bytesPerRow + x * 4 + 1]) < limit { ink.append((Double(x), Double(y))) }
        }
        guard ink.count > 300 else { return nil }
        if ink.count > 60_000 { let step = ink.count / 60_000 + 1; ink = stride(from: 0, to: ink.count, by: step).map { ink[$0] } }

        // At the right angle the ink piles up into few rows.
        let reach = c.width + c.height
        func score(_ degrees: Double) -> Double {
            let s = sin(degrees * .pi / 180), k = cos(degrees * .pi / 180)
            var rows = [Int](repeating: 0, count: reach * 2)
            for (x, y) in ink { rows[Int(y * k + x * s) + reach] += 1 }
            return rows.reduce(0) { $0 + Double($1) * Double($1) }
        }
        var best = (angle: 0.0, score: score(0))
        let flat = best.score
        for a in stride(from: -12.0, through: 12.0, by: 0.25) { let v = score(a); if v > best.score { best = (a, v) } }
        for a in stride(from: best.angle - 0.25, through: best.angle + 0.25, by: 0.05) { let v = score(a); if v > best.score { best = (a, v) } }
        guard abs(best.angle) >= 0.15, best.score > flat * 1.03 else { return nil }
        return CGFloat(best.angle)
    }

    /// The turn that undoes `degrees`, about the middle of the page.
    static func transform(undoing degrees: CGFloat, on page: PDFPage) -> CGAffineTransform {
        let box = page.bounds(for: .cropBox)
        return CGAffineTransform(translationX: box.midX, y: box.midY)
            .rotated(by: -degrees * .pi / 180)
            .translatedBy(x: -box.midX, y: -box.midY)
    }

    /// A one-page document holding the straightened content, as PDF data.
    static func redraw(_ page: PDFPage, with turn: CGAffineTransform) -> Data? {
        guard let content = page.pageRef else { return nil }
        let data = NSMutableData()
        var media = page.bounds(for: .mediaBox)
        guard let consumer = CGDataConsumer(data: data), let c = CGContext(consumer: consumer, mediaBox: &media, nil) else { return nil }
        c.beginPDFPage(nil)
        c.setFillColor(.white)
        c.fill(media)
        c.concatenate(turn)
        c.drawPDFPage(content)
        c.endPDFPage()
        c.closePDF()
        return data as Data
    }
}
