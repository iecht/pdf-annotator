import AppKit
import PDFKit

/// A note is written straight onto the page: black text on a pale tint.
enum Note {
    static let sizes: [CGFloat] = [9, 10, 12, 14, 18, 24, 32]
    /// The size for new notes, remembered between launches.
    static var size: CGFloat {
        get { let v = UserDefaults.standard.double(forKey: "noteSize"); return v > 0 ? v : 12 }
        set { UserDefaults.standard.set(Double(newValue), forKey: "noteSize") }
    }
    /// About one line of twenty characters.
    static func maxWidth(_ size: CGFloat) -> CGFloat { size * 20 }
    private static let sizeKey = PDFAnnotationKey(rawValue: "/NoteSize")
    static func size(of a: PDFAnnotation) -> CGFloat {
        if let s = a.value(forAnnotationKey: sizeKey) as? String, let v = Double(s) { return v }
        return a.font?.pointSize ?? 12
    }
    static func font(_ size: CGFloat) -> NSFont { NSFont(name: "PingFangSC-Regular", size: size) ?? .systemFont(ofSize: size) }

    static func tint(_ color: NSColor) -> NSColor {
        let base = color.usingColorSpace(.sRGB) ?? .systemYellow
        return base.blended(withFraction: 0.55, of: .white) ?? base
    }

    /// Box size for the text, with the margin PDFKit keeps inside free text.
    static func fit(_ text: String, _ size: CGFloat) -> NSSize {
        let box = (text as NSString).boundingRect(with: NSSize(width: maxWidth(size), height: 4000),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font(size)])
        return NSSize(width: ceil(box.width) + 4, height: ceil(box.height) + 4)
    }

    /// The whole text of a collapsed note, kept in the annotation itself.
    private static let fullKey = PDFAnnotationKey(rawValue: "/FullContents")
    private static let more = "… ＋"
    private static let markKey = PDFAnnotationKey(rawValue: "/PDFAnnotatorNote")

    /// A long note can be left open.
    private static let expandedKey = PDFAnnotationKey(rawValue: "/NoteExpanded")
    static func isExpanded(_ a: PDFAnnotation) -> Bool { a.value(forAnnotationKey: expandedKey) != nil }
    /// Whether the note has anything to fold away.
    static func canCollapse(_ a: PDFAnnotation) -> Bool { let t = text(of: a); return preview(t, size(of: a)) != t }

    static func isOurs(_ a: PDFAnnotation) -> Bool { a.type == "FreeText" && a.value(forAnnotationKey: markKey) != nil }

    /// What the page shows: the text if it fits on one line, else its start and a plus.
    static func preview(_ text: String, _ size: CGFloat) -> String {
        func fits(_ s: String) -> Bool { (s as NSString).size(withAttributes: [.font: font(size)]).width <= maxWidth(size) }
        let first = text.components(separatedBy: .newlines)[0]
        if first == text && fits(text) { return text }
        var start = first
        while !start.isEmpty && !fits(start + more) { start.removeLast() }
        return start + more
    }

    static func text(of annotation: PDFAnnotation) -> String {
        // Trust the stored text only while the page still shows its preview:
        // another app may have edited the note since.
        let shown = annotation.contents ?? ""
        if let full = annotation.value(forAnnotationKey: fullKey) as? String, preview(full, size(of: annotation)) == shown { return full }
        return shown
    }

    /// Page space does not turn with the page: these map between a note box and
    /// the corner that appears top left when the page is shown rotated.
    static func bounds(topLeft p: NSPoint, _ s: NSSize, rotation: Int) -> NSRect {
        switch (rotation % 360 + 360) % 360 {
        case 90: return NSRect(x: p.x, y: p.y, width: s.height, height: s.width)
        case 180: return NSRect(x: p.x - s.width, y: p.y, width: s.width, height: s.height)
        case 270: return NSRect(x: p.x - s.height, y: p.y - s.width, width: s.height, height: s.width)
        default: return NSRect(x: p.x, y: p.y - s.height, width: s.width, height: s.height)
        }
    }
    static func topLeft(of r: NSRect, rotation: Int) -> NSPoint {
        switch (rotation % 360 + 360) % 360 {
        case 90: return NSPoint(x: r.minX, y: r.minY)
        case 180: return NSPoint(x: r.maxX, y: r.minY)
        case 270: return NSPoint(x: r.maxX, y: r.maxY)
        default: return NSPoint(x: r.minX, y: r.maxY)
        }
    }
    /// A point moved right and down as seen on screen.
    static func shift(_ p: NSPoint, right: CGFloat, down: CGFloat, rotation: Int) -> NSPoint {
        switch (rotation % 360 + 360) % 360 {
        case 90: return NSPoint(x: p.x + down, y: p.y + right)
        case 180: return NSPoint(x: p.x - right, y: p.y + down)
        case 270: return NSPoint(x: p.x - down, y: p.y - right)
        default: return NSPoint(x: p.x + right, y: p.y - down)
        }
    }

    /// `topLeft` stays fixed while the box grows with its text.
    static func annotation(_ text: String, topLeft: NSPoint, color: NSColor, size: CGFloat, rotation: Int,
                           expanded: Bool = false) -> PDFAnnotation {
        let shown = expanded ? text : preview(text, size)
        let s = fit(shown, size)
        let a = PDFAnnotation(bounds: bounds(topLeft: topLeft, s, rotation: rotation),
                              forType: .freeText, withProperties: nil)
        a.font = font(size)
        a.fontColor = .black
        a.color = color
        let border = PDFBorder()
        border.lineWidth = 0
        a.border = border
        a.contents = shown
        a.setValue("1", forAnnotationKey: markKey)
        a.setValue("\(Double(size))", forAnnotationKey: sizeKey)
        if expanded { a.setValue("1", forAnnotationKey: expandedKey) }
        if shown != text { a.setValue(text, forAnnotationKey: fullKey) }
        return a
    }
}

/// The editor that sits on the page while a note is being typed.
final class NoteEditor: NSTextView {
    var finish: (() -> Void)?
    /// Text size on the page, and how many view units one page point takes.
    var pointSize: CGFloat = 12
    var scale: CGFloat = 1
    override func cancelOperation(_ sender: Any?) { finish?() }
    override func keyDown(with event: NSEvent) {
        // While an input method is composing, Return belongs to it.
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, !hasMarkedText(), event.modifierFlags.intersection([.shift, .option]).isEmpty {
            finish?()
        } else {
            super.keyDown(with: event)
        }
    }
    override func didChangeText() {
        super.didChangeText()
        fitToText()
    }
    // Text an input method is still composing does not count as a change yet.
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        fitToText()
    }

    func restyle() {
        font = Note.font(pointSize * scale)
        // Offsets measured against PDFKit's drawing of the finished note, so the
        // text does not jump when editing starts or ends.
        textContainerInset = NSSize(width: 0, height: (2.6 + 0.072 * pointSize) * scale)
        // Lines break at the finished note's width, whatever the box's size is.
        textContainer?.lineFragmentPadding = 2.33 * scale
        textContainer?.widthTracksTextView = false
        textContainer?.containerSize = NSSize(width: (Note.maxWidth(pointSize) + 2 * 2.33) * scale + 1,
                                              height: .greatestFiniteMagnitude)
        isHorizontallyResizable = false
        isVerticallyResizable = false
        fitToText()
    }

    /// The box is as large as what the text system has laid out.
    private func fitToText() {
        guard let layout = layoutManager, let container = textContainer else { return }
        layout.ensureLayout(for: container)
        // Includes the empty line after a final line break.
        let used = layout.usedRect(for: container)
        let least = string.isEmpty ? Note.fit(L("输入批注"), pointSize).width * scale : 60
        let width = max(used.maxX + 2, least)
        let height = used.height + max(4 * scale, textContainerInset.height + 1)
        // The top edge stays put (the parent view is not flipped).
        let top = superview?.isFlipped == true ? frame.minY : frame.maxY
        frame = NSRect(x: frame.minX, y: superview?.isFlipped == true ? top : top - height,
                       width: width, height: height)
        needsDisplay = true
    }
}
