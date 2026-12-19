import PDFKit

/// Where every character of a page sits, for turning a drag into a range.
/// PDFKit's `selection(from:to:)` and `characterIndex(at:)` drift off by many
/// characters on some pages (seen with tables set in Helvetica and San
/// Francisco); selecting by character range stays correct, so build on that.
final class CharMap {
    private let boxes: [(index: Int, rect: NSRect)]
    let length: Int
    private weak var page: PDFPage?

    private static let cache = NSMapTable<PDFPage, CharMap>.weakToStrongObjects()
    static func of(_ page: PDFPage) -> CharMap {
        if let map = cache.object(forKey: page) { return map }
        let map = CharMap(page)
        cache.setObject(map, forKey: page)
        return map
    }

    private init(_ page: PDFPage) {
        self.page = page
        let text = (page.string ?? "") as NSString
        length = text.length
        boxes = (0..<text.length).compactMap { i in
            guard let c = UnicodeScalar(text.character(at: i)), !CharacterSet.whitespacesAndNewlines.contains(c),
                  let r = page.selection(for: NSRange(location: i, length: 1))?.bounds(for: page),
                  [r.minX, r.minY, r.width, r.height].allSatisfy({ $0.isFinite && abs($0) < 100_000 }),
                  r.width > 0, r.height > 0 else { return nil }
            return (i, r)
        }
    }

    /// The caret position nearest to a point: characters on the pointed line
    /// come first, then the closest one sideways.
    func caret(at p: NSPoint) -> Int {
        // Compared as shown on screen, so that lines are horizontal even on a
        // turned page (sideways scans, for example).
        let turn = page?.transform(for: .cropBox) ?? .identity
        let p = p.applying(turn)
        func distance(_ box: NSRect) -> (CGFloat, CGFloat) {
            let r = box.applying(turn)
            return (max(0, r.minY - p.y, p.y - r.maxY), max(0, r.minX - p.x, p.x - r.maxX))
        }
        guard let hit = boxes.min(by: { distance($0.rect) < distance($1.rect) }) else { return 0 }
        return p.x < hit.rect.applying(turn).midX ? hit.index : hit.index + 1
    }

    /// The characters whose middle lies in a rectangle, in reading order.
    func text(in rect: NSRect, of page: PDFPage) -> String {
        let inside = boxes.filter { rect.contains(NSPoint(x: $0.rect.midX, y: $0.rect.midY)) }.map(\.index)
        guard let first = inside.first, let last = inside.last else { return "" }
        return page.selection(for: NSRange(location: first, length: last - first + 1))?.string ?? ""
    }
}
