import AppKit
// Writes samples/lorem-ipsum.pdf: placeholder text and a table, for trying out
// selection, highlighting and notes.   swift samples/make-sample.swift
let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("lorem-ipsum.pdf")
var box = CGRect(x: 0, y: 0, width: 595, height: 842)
let pdf = CGContext(url as CFURL, mediaBox: &box, nil)!

func text(_ s: String, _ rect: NSRect, size: CGFloat = 12, weight: NSFont.Weight = .regular) {
    let style = NSMutableParagraphStyle()
    style.lineSpacing = 4
    (s as NSString).draw(with: rect, options: [.usesLineFragmentOrigin],
        attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .paragraphStyle: style], context: nil)
}
let lorem = "Lorem ipsum dolor sit amet, consectetur adipiscing elit. Sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat."
let more = "Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum."
let rows = [["Item", "Description", "Points"],
            ["Lorem ipsum", "Dolor sit amet consectetur", "10"],
            ["Adipiscing", "Sed do eiusmod tempor", "5"],
            ["Incididunt", "Ut labore et dolore magna aliqua,\nquis nostrud exercitation", "20"]]

for page in 1...2 {
    pdf.beginPDFPage(nil)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: false)
    text("Lorem Ipsum Sample — Page \(page)", NSRect(x: 60, y: 760, width: 475, height: 28), size: 20, weight: .bold)
    text(lorem, NSRect(x: 60, y: 660, width: 475, height: 80))
    let columns: [CGFloat] = [60, 180, 455, 535]
    for (r, row) in rows.enumerated() {
        let top = 630 - CGFloat(r) * 48
        for (c, cell) in row.enumerated() {
            let frame = NSRect(x: columns[c], y: top - 48, width: columns[c + 1] - columns[c], height: 48)
            NSColor.black.setStroke()
            NSBezierPath(rect: frame).stroke()
            text(cell, frame.insetBy(dx: 8, dy: 6), weight: r == 0 ? .semibold : .regular)
        }
    }
    text(more, NSRect(x: 60, y: 320, width: 475, height: 90))
    pdf.endPDFPage()
}
pdf.closePDF()
print("wrote", url.path)
