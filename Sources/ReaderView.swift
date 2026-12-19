import AppKit
import PDFKit

enum Tool: Int { case select, highlight, note, ink }

final class ReaderView: PDFView, PDFPageOverlayViewProvider {
    var tool = Tool.select
    var color = NSColor.systemYellow
    weak var reader: ReaderController?
    private var pendingEdit: DispatchWorkItem?
    var spans: [TextSpan] = [] { didSet { redrawOverlays() } }
    var found: [TextSpan] = [] { didSet { redrawOverlays() } }
    private let overlays = NSHashTable<SpanOverlay>.weakObjects()
    /// The shape being drawn; the overlay shows it until the mouse is released.
    private(set) var stroke: (page: PDFPage, points: [NSPoint])? { didSet { redrawOverlays() } }

    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
        let overlay = SpanOverlay()
        overlay.reader = self
        overlay.page = page
        overlays.add(overlay)
        return overlay
    }
    func redrawOverlays() { overlays.allObjects.forEach { $0.needsDisplay = true } }

    private func locate(_ event: NSEvent, nearest: Bool = false) -> (PDFPage, NSPoint)? {
        let p = convert(event.locationInWindow, from: nil)
        guard let page = page(for: p, nearest: nearest) else { return nil }
        return (page, convert(p, to: page))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pendingEdit?.cancel()
        reader?.commitNote()
        guard let (page, point) = locate(event) else { spans = []; return }
        let hit = page.annotation(at: point)
        if hit?.type == "Link" || hit?.type == "Widget" { return super.mouseDown(with: event) }
        reader?.selected = hit.map { ($0, page) }
        // Notes can be moved or edited with the selection and note tools.
        if let hit, tool == .select || tool == .note, hit.type == "FreeText" || hit.type == "Text" {
            // Double-click folds or unfolds a long note.
            if event.clickCount == 2, Note.isOurs(hit), Note.canCollapse(hit), !Note.isPinned(hit) {
                reader?.setNote(hit, on: page, expanded: !Note.isExpanded(hit), pinned: false)
                return
            }
            return dragNote(hit, on: page, from: point)
        }
        switch tool {
        case .ink: stroke = (page, [point])
        case .note: reader?.addNote(at: point, on: page)
        case .select, .highlight: selectText(with: event, from: point, on: page)
        }
    }

    /// Follows the drag and selects character by character.
    private func selectText(with down: NSEvent, from start: NSPoint, on page: PDFPage) {
        spans = []
        guard let document, let geometry = reader?.file.geometry else { return }
        let first = document.index(for: page)
        reader?.suggestRecognition(page: first)
        reader?.file.addShapes(page: first)
        if down.clickCount > 1, let copy = geometry.page(at: first),
           let unit = down.clickCount == 2 ? copy.selectionForWord(at: start) : copy.selectionForLine(at: start) {
            spans = [TextSpan(unit, on: copy, index: first)].compactMap { $0 }
        }
        while let event = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if event.type == .leftMouseUp { break }
            autoscroll(with: event)
            guard let (other, end) = locate(event, nearest: true) else { continue }
            let last = document.index(for: other)
            let top = min(first, last), bottom = max(first, last)
            (top...bottom).forEach { reader?.file.addShapes(page: $0) }
            spans = (top...bottom).compactMap { i in
                guard let copy = geometry.page(at: i) else { return nil }
                copy.rotation = document.page(at: i)?.rotation ?? copy.rotation
                let map = CharMap.of(copy)
                // Carets of the two ends; pages in between are taken whole.
                var carets: [Int] = []
                if i == first { carets.append(map.caret(at: start)) }
                if i == last { carets.append(map.caret(at: end)) }
                if carets.count == 1 { carets.append(i == top ? map.length : 0) }
                if carets.isEmpty { carets = [0, map.length] }
                let from = carets.min()!, to = carets.max()!
                guard to > from, let selection = copy.selection(for: NSRange(location: from, length: to - from)) else { return nil }
                return TextSpan(selection, on: copy, index: i)
            }
        }
        if tool == .highlight { reader?.highlightSelection(nil) }
    }

    private func dragNote(_ note: PDFAnnotation, on page: PDFPage, from start: NSPoint) {
        var bounds = note.bounds
        var moved = false
        while let event = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if event.type == .leftMouseUp { break }
            let p = convert(convert(event.locationInWindow, from: nil), to: page)
            if !moved && hypot(p.x - start.x, p.y - start.y) < 3 { continue }
            moved = true
            note.bounds = bounds.offsetBy(dx: p.x - start.x, dy: p.y - start.y)
            needsDisplay = true
            redrawOverlays()
        }
        if moved {
            swap(&bounds, &note.bounds) // restore, then apply as one undoable step
            reader?.file.move(note, on: page, to: bounds)
        } else if Note.isOurs(note), Note.canCollapse(note), !Note.isPinned(note) {
            // Wait to see whether a second click follows before editing.
            let edit = DispatchWorkItem { [weak self] in self?.reader?.editNote(note, on: page) }
            pendingEdit = edit
            DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: edit)
        } else {
            reader?.editNote(note, on: page)
        }
    }

    // MARK: - Context menu

    private var clicked: (note: PDFAnnotation, page: PDFPage)?

    override func menu(for event: NSEvent) -> NSMenu? {
        pendingEdit?.cancel()
        reader?.commitNote()
        guard let (page, point) = locate(event), let note = page.annotation(at: point), Note.isOurs(note),
              document?.allowsCommenting == true else { return super.menu(for: event) }
        clicked = (note, page)
        reader?.selected = (note, page)
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, on: Bool = false, enabled: Bool = true) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
            item.isEnabled = enabled
        }
        let long = Note.canCollapse(note), pinned = Note.isPinned(note)
        add(L("保持展开"), #selector(toggleExpanded(_:)), on: Note.isExpanded(note), enabled: long && !pinned)
        add(L("固定当前状态"), #selector(togglePinned(_:)), on: pinned, enabled: long)
        menu.addItem(.separator())
        add(L("编辑批注"), #selector(editClicked(_:)))
        add(L("删除批注"), #selector(deleteClicked(_:)))
        return menu
    }
    @objc private func toggleExpanded(_ s: Any?) {
        guard let c = clicked else { return }
        reader?.setNote(c.note, on: c.page, expanded: !Note.isExpanded(c.note), pinned: Note.isPinned(c.note))
    }
    @objc private func togglePinned(_ s: Any?) {
        guard let c = clicked else { return }
        reader?.setNote(c.note, on: c.page, expanded: Note.isExpanded(c.note), pinned: !Note.isPinned(c.note))
    }
    @objc private func editClicked(_ s: Any?) { if let c = clicked { reader?.editNote(c.note, on: c.page) } }
    @objc private func deleteClicked(_ s: Any?) { reader?.deleteAnnotation(s) }

    override func mouseDragged(with event: NSEvent) {
        guard tool == .ink, let page = stroke?.page else { return super.mouseDragged(with: event) }
        stroke?.points.append(convert(convert(event.locationInWindow, from: nil), to: page))
    }

    override func mouseUp(with event: NSEvent) {
        guard tool == .ink, let s = stroke else { return super.mouseUp(with: event) }
        stroke = nil
        guard s.points.count > 1 else { return }
        reader?.file.add([(shapeAnnotation(Shape.recognize(s.points)), s.page)], name: L("形状"))
    }

    override func copy(_ sender: Any?) {
        guard !spans.isEmpty, document?.allowsCopying == true else { return }
        NSPasteboard.general.clearContents()
        let text = spans.map { ShapeText.readable($0.string) }.filter { !$0.isEmpty }.joined(separator: "\n")
        NSPasteboard.general.setString(text, forType: .string)
    }

    override func selectAll(_ sender: Any?) {
        guard let document, let page = currentPage else { return }
        let index = document.index(for: page)
        guard let copy = reader?.file.geometry?.page(at: index),
              let all = copy.selection(for: copy.bounds(for: .cropBox)) else { return }
        spans = [TextSpan(all, on: copy, index: index)].compactMap { $0 }
    }

    var strokeColor: NSColor { color == .systemYellow ? .systemRed : color }

    private func shapeAnnotation(_ shape: Shape) -> PDFAnnotation {
        switch shape {
        case .rectangle(let r): return outline(r, .square)
        case .ellipse(let r): return outline(r, .circle)
        case .line(let a, let b): return inkAnnotation([a, b])
        case .triangle(let a, let b, let c): return inkAnnotation([a, b, c, a])
        case .freehand(let points): return inkAnnotation(points)
        }
    }

    private func outline(_ rect: NSRect, _ type: PDFAnnotationSubtype) -> PDFAnnotation {
        let annotation = PDFAnnotation(bounds: rect.insetBy(dx: -1, dy: -1), forType: type, withProperties: nil)
        let border = PDFBorder()
        border.lineWidth = 2
        annotation.border = border
        annotation.color = strokeColor
        return annotation
    }

    private func inkAnnotation(_ points: [NSPoint]) -> PDFAnnotation {
        let width: CGFloat = 2
        let xs = points.map(\.x), ys = points.map(\.y)
        let bounds = NSRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            .insetBy(dx: -width, dy: -width)
        let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: points[0].x - bounds.minX, y: points[0].y - bounds.minY))
        for p in points.dropFirst() { path.line(to: NSPoint(x: p.x - bounds.minX, y: p.y - bounds.minY)) }
        path.lineWidth = width
        let border = PDFBorder()
        border.lineWidth = width
        annotation.border = border
        annotation.color = strokeColor
        annotation.add(path)
        return annotation
    }
}
