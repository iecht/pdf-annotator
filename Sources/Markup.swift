import AppKit
import PDFKit

enum Markup {
    /// One annotation per page, one quad per selected line.
    static func annotations(for spans: [TextSpan], in document: PDFDocument,
                            type: PDFAnnotationSubtype, color: NSColor) -> [(PDFAnnotation, PDFPage)] {
        spans.compactMap { span in
            guard let page = document.page(at: span.page), let first = span.rects.first else { return nil }
            let union = span.rects.dropFirst().reduce(first) { $0.union($1) }
            let annotation = PDFAnnotation(bounds: union, forType: type, withProperties: nil)
            annotation.color = color
            // Quad points are relative to the annotation's origin: TL, TR, BL, BR.
            annotation.quadrilateralPoints = span.rects.flatMap { r -> [NSValue] in
                let q = r.offsetBy(dx: -union.minX, dy: -union.minY)
                return [NSPoint(x: q.minX, y: q.maxY), NSPoint(x: q.maxX, y: q.maxY),
                        NSPoint(x: q.minX, y: q.minY), NSPoint(x: q.maxX, y: q.minY)].map { NSValue(point: $0) }
            }
            return (annotation, page)
        }
    }

    /// One rectangle per selected line, built from the character ranges:
    /// selectionsByLine() can return {inf, inf, 0, 0} inside table cells.
    static func lineRects(of selection: PDFSelection, on page: PDFPage) -> [NSRect] {
        let text = (page.string ?? "") as NSString
        var rects: [NSRect] = []
        for i in 0..<selection.numberOfTextRanges(on: page) {
            var rest = NSIntersectionRange(selection.range(at: i, on: page), NSRange(location: 0, length: text.length))
            while rest.length > 0 {
                let newline = text.rangeOfCharacter(from: .newlines, options: [], range: rest)
                let end = newline.location == NSNotFound ? NSMaxRange(rest) : newline.location
                // Trailing spaces would stretch the box into the next table cell.
                var from = rest.location, to = end
                let isBlank = { (i: Int) in UnicodeScalar(text.character(at: i)).map(CharacterSet.whitespaces.contains) ?? false }
                while from < to, isBlank(from) { from += 1 }
                while to > from, isBlank(to - 1) { to -= 1 }
                if to > from, let line = page.selection(for: NSRange(location: from, length: to - from)) {
                    let r = line.bounds(for: page)
                    if [r.minX, r.minY, r.width, r.height].allSatisfy({ $0.isFinite && abs($0) < 100_000 }),
                       r.width > 0.5, r.height > 0.5 { rects.append(r) }
                }
                let next = newline.location == NSNotFound ? end : NSMaxRange(newline)
                rest = NSRange(location: next, length: NSMaxRange(rest) - next)
            }
        }
        return rects
    }
}
