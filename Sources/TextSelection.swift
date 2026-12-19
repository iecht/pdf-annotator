import AppKit
import PDFKit

/// Our own text selection, one entry per page. PDFView's built-in drag picks up
/// a whole table cell at a time, so characters are measured on an undisplayed
/// copy of the document and drawn in an overlay.
struct TextSpan {
    var page: Int
    var rects: [NSRect]
    var string: String

    init?(_ selection: PDFSelection, on copy: PDFPage, index: Int) {
        let lines = Markup.lineRects(of: selection, on: copy)
        guard !lines.isEmpty else { return nil }
        page = index
        rects = lines
        string = selection.string ?? ""
    }
}

final class SpanOverlay: NSView {
    weak var reader: ReaderView?
    var page: PDFPage?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let reader, let page, let document = reader.document else { return }
        let index = document.index(for: page)
        if let stroke = reader.stroke, stroke.page === page {
            let points = stroke.points.map { convert(reader.convert($0, from: page), from: reader) }
            let path = NSBezierPath()
            path.move(to: points[0])
            points.dropFirst().forEach { path.line(to: $0) }
            path.lineWidth = 2 * bounds.width / max(1, reader.convert(reader.convert(bounds, from: self), to: page).width)
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            reader.strokeColor.setStroke()
            path.stroke()
        }
        for (spans, color) in [(reader.found, NSColor.systemYellow.withAlphaComponent(0.4)),
                               (reader.spans, NSColor.selectedTextBackgroundColor.withAlphaComponent(0.45))] {
            color.setFill()
            for span in spans where span.page == index {
                for r in span.rects { convert(reader.convert(r, from: page), from: reader).fill(using: .sourceOver) }
            }
        }
    }
}
