import AppKit
import PDFKit

/// The NSDocument gives the standard macOS behaviour: unsaved dot, save prompt
/// on close, Save As, recent files, window tabs.
final class PDFFile: NSDocument {
    private(set) var pdf = PDFDocument()
    private var backedUp = false
    private var source = Data()
    /// A copy that is never displayed. PDFKit can return {inf, inf, 0, 0} for
    /// text on a page that a PDFView is showing and selecting; the copy does not.
    private(set) lazy var geometry = PDFDocument(data: source)

    /// Keeps the documents behind recognized pages alive.
    private var textLayers: [PDFDocument] = []

    /// Puts recognized text under page `index` of the geometry copy.
    func setText(_ lines: [OCR.Line], page index: Int) {
        guard let geometry, let old = geometry.page(at: index), let layer = OCR.textPage(lines, like: old),
              let new = layer.page(at: 0) else { return }
        textLayers.append(layer)
        geometry.removePage(at: index)
        geometry.insert(new, at: index)
    }

    /// Recognized lines per page, and the pages already given stand-in shapes.
    private var recognized: [Int: [OCR.Line]] = [:]
    private var shaped = Set<Int>()

    func setRecognized(_ lines: [OCR.Line], page index: Int) {
        recognized[index] = lines
        shaped.remove(index)
        setText(lines, page: index)
    }

    /// Before selecting on a scanned page: whatever has no recognized text gets
    /// character shapes, so that it can still be highlighted.
    func addShapes(page index: Int) {
        loadText(page: index)
        guard !shaped.contains(index), let page = pdf.page(at: index), let copy = geometry?.page(at: index) else { return }
        let lines = recognized[index] ?? []
        guard !lines.isEmpty || OCR.needsText(copy) else { return }
        shaped.insert(index)
        let taken = lines.map { line -> CGRect in
            let xs = line.quad.map { $0[0] }, ys = line.quad.map { $0[1] }
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!).insetBy(dx: -2, dy: -2)
        }
        let extra = ShapeText.glyphs(on: page).filter { g in
            let middle = CGPoint(x: (g.quad[0][0] + g.quad[2][0]) / 2, y: (g.quad[0][1] + g.quad[2][1]) / 2)
            return !taken.contains { $0.contains(middle) }
        }
        if !extra.isEmpty { setText(lines + extra, page: index) }
    }

    private var looked = Set<Int>()

    /// The words of page `index`: recognized ones, else the PDF's own.
    func pageText(_ index: Int) -> String? {
        loadText(page: index)
        if let lines = recognized[index] { return lines.map(\.text).joined(separator: "\n") }
        guard let page = pdf.page(at: index) else { return nil }
        if !OCR.needsText(page) { return page.string }
        return OCR.hasCache ? OCR.cached(page)?.map(\.text).joined(separator: "\n") : nil
    }

    /// A page recognized earlier gets its text back without running OCR again.
    func loadText(page index: Int) {
        guard OCR.hasCache, !looked.contains(index), let copy = geometry?.page(at: index) else { return }
        looked.insert(index)
        if OCR.needsText(copy), let page = pdf.page(at: index), let lines = OCR.cached(page) { setRecognized(lines, page: index) }
    }

    override class var autosavesInPlace: Bool { false }

    static var backupDirectory: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PDF Annotator/backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    override func close() {
        windowControllers.forEach { ($0 as? ReaderController)?.cancelRecognition(nil) }
        super.close()
    }

    override func makeWindowControllers() {
        addWindowController(ReaderController(file: self))
    }

    override func read(from url: URL, ofType typeName: String) throws {
        // Load from memory so that saving over the file cannot affect the open copy.
        let data = try Data(contentsOf: url)
        guard let doc = PDFDocument(data: data) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        dropCompanions(from: doc)
        restoreNotes(in: doc)
        pdf = doc
        source = data
        geometry = PDFDocument(data: data)
        textLayers = []
        recognized = [:]
        shaped = []
        redrawn = [:]
        looked = []
        backedUp = false
        windowControllers.forEach { ($0 as? ReaderController)?.documentReloaded() }
    }

    override func data(ofType typeName: String) throws -> Data {
        // Rewriting an encrypted file could silently drop its protection.
        guard !pdf.isEncrypted else { throw Failure(L("这是加密的 PDF，为避免丢失加密保护，不能存储改动。")) }
        let companions = addCompanions()
        let written = pdf.dataRepresentation()
        companions.forEach { $0.page?.removeAnnotation($0) }
        guard let data = written, PDFDocument(data: data)?.pageCount == pdf.pageCount else {
            throw Failure(L("生成的 PDF 无法读回，原文件没有改动。"))
        }
        return data
    }

    private var pageList: [PDFPage] { (0..<pdf.pageCount).compactMap { pdf.page(at: $0) } }

    /// Preview does not list free text, and a collapsed note shows only its
    /// start on the page. So each note is saved with a hidden standard sticky
    /// note holding the full text: Preview lists it, and nothing is drawn.
    private func addCompanions() -> [PDFAnnotation] {
        pageList.flatMap { page in
            page.annotations.filter(Note.isOurs).map { note in
                let copy = PDFAnnotation(bounds: NSRect(x: note.bounds.minX, y: note.bounds.minY, width: 20, height: 20),
                                         forType: .text, withProperties: nil)
                copy.contents = Note.text(of: note)
                copy.color = note.color
                copy.userName = note.userName
                copy.modificationDate = note.modificationDate
                copy.shouldDisplay = false
                copy.shouldPrint = false
                page.addAnnotation(copy)
                return copy
            }
        }
    }

    /// Inside this app the note itself is the only copy. A sticky note whose
    /// text no longer matches was edited elsewhere, so it is kept.
    private func dropCompanions(from document: PDFDocument) {
        for page in (0..<document.pageCount).compactMap({ document.page(at: $0) }) {
            let texts = Set(page.annotations.filter(Note.isOurs).map(Note.text(of:)))
            for a in page.annotations where a.type == "Text" && !a.shouldDisplay && texts.contains(a.contents ?? "") {
                if let popup = a.popup { page.removeAnnotation(popup) }
                page.removeAnnotation(a)
            }
        }
    }

    /// PDFKit does not read back a note as it was written: the font comes back
    /// as Helvetica, and after another save the tint moves to the interior
    /// colour. Rebuild each note so it looks the same after reopening.
    private func restoreNotes(in document: PDFDocument) {
        for page in (0..<document.pageCount).compactMap({ document.page(at: $0) }) {
            for old in page.annotations.filter(Note.isOurs) {
                let new = Note.annotation(Note.text(of: old),
                                          topLeft: Note.topLeft(of: old.bounds, rotation: page.rotation),
                                          color: old.interiorColor ?? old.color, size: Note.size(of: old),
                                          rotation: page.rotation,
                                          expanded: Note.isExpanded(old))
                new.userName = old.userName
                new.modificationDate = old.modificationDate
                page.removeAnnotation(old)
                page.addAnnotation(new)
            }
        }
    }

    override func save(to url: URL, ofType typeName: String, for operation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        // Keep a copy of the untouched file before the first overwrite.
        if operation == .saveOperation, !backedUp, Preferences.backup, FileManager.default.fileExists(atPath: url.path) {
            let format = DateFormatter()
            format.dateFormat = "yyyyMMdd-HHmmss-SSS"
            let name = "\(url.deletingPathExtension().lastPathComponent)-\(format.string(from: Date())).pdf"
            do {
                try FileManager.default.copyItem(at: url, to: Self.backupDirectory.appendingPathComponent(name))
                backedUp = true
            } catch {
                completionHandler(error)
                return
            }
        }
        super.save(to: url, ofType: typeName, for: operation, completionHandler: completionHandler)
    }

    override func printOperation(withSettings settings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        let info = NSPrintInfo(dictionary: settings)
        guard let op = pdf.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: true) else {
            throw Failure(L("无法打印这份文件。"))
        }
        return op
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// A note still being typed belongs to the document before saving or closing.
    private func commitNotes() { windowControllers.forEach { ($0 as? ReaderController)?.commitNote() } }

    override func save(_ sender: Any?) {
        commitNotes()
        super.save(sender)
    }

    override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?,
                           contextInfo: UnsafeMutableRawPointer?) {
        commitNotes()
        super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
    }

    func replace(_ old: PDFAnnotation, with new: PDFAnnotation, on page: PDFPage) {
        page.removeAnnotation(old)
        sign(new)
        page.addAnnotation(new)
        undoManager?.registerUndo(withTarget: self) { $0.replace(new, with: old, on: page) }
        undoManager?.setActionName(L("编辑批注"))
        changed()
    }

    func move(_ annotation: PDFAnnotation, on page: PDFPage, to bounds: NSRect) {
        let old = annotation.bounds
        page.removeAnnotation(annotation)
        annotation.bounds = bounds
        page.addAnnotation(annotation)
        undoManager?.registerUndo(withTarget: self) { $0.move(annotation, on: page, to: old) }
        undoManager?.setActionName(L("移动批注"))
        changed()
    }

    /// Turns pages in steps of 90 degrees; saved with the file.
    func rotate(_ pages: [PDFPage], by degrees: Int) {
        guard !pages.isEmpty, pdf.allowsDocumentChanges || !pdf.isEncrypted else { return }
        for page in pages {
            page.rotation = ((page.rotation + degrees) % 360 + 360) % 360
            // Note text stays upright, so its box swaps width and height in place.
            for note in page.annotations where Note.isOurs(note) && degrees % 180 != 0 {
                let r = note.bounds
                page.removeAnnotation(note)
                note.bounds = NSRect(x: r.midX - r.height / 2, y: r.midY - r.width / 2, width: r.height, height: r.width)
                page.addAnnotation(note)
            }
        }
        undoManager?.registerUndo(withTarget: self) { $0.rotate(pages, by: -degrees) }
        undoManager?.setActionName(L("旋转"))
        windowControllers.forEach { ($0 as? ReaderController)?.pagesRotated() }
    }

    // MARK: - Straightening scans

    /// The content a straightened page was drawn from.
    private var redrawn: [ObjectIdentifier: Data] = [:]

    /// Returns the angle that was corrected, or nil if the page was left alone.
    func straighten(page index: Int) -> CGFloat? {
        guard let old = pdf.page(at: index), let angle = Deskew.angle(of: old) else { return nil }
        let turn = Deskew.transform(undoing: angle, on: old)
        // Redraw from a copy that was never on screen: macOS adds its own live
        // text to a displayed scan, which would end up in the file.
        let origin = redrawn[ObjectIdentifier(old)]
        guard let original = PDFDocument(data: origin ?? source), let content = original.page(at: origin == nil ? index : 0),
              let data = Deskew.redraw(content, with: turn),
              let shown = PDFDocument(data: data), let hidden = PDFDocument(data: data),
              let new = shown.page(at: 0), let copy = hidden.page(at: 0) else { return nil }
        for page in [new, copy] {
            page.setBounds(old.bounds(for: .cropBox), for: .cropBox)
            page.rotation = old.rotation
        }
        // Annotations keep their size and move with the spot they were on.
        let bounds = old.annotations.map { a -> NSRect in
            let middle = CGPoint(x: a.bounds.midX, y: a.bounds.midY), moved = middle.applying(turn)
            return a.bounds.offsetBy(dx: moved.x - middle.x, dy: moved.y - middle.y)
        }
        // Recognized text turns with the page, so it need not be read again.
        let lines = OCR.needsText(copy) ? OCR.cached(old)?.map { line in
            OCR.Line(text: line.text, quad: line.quad.map { q in
                let p = CGPoint(x: q[0], y: q[1]).applying(turn)
                return [p.x, p.y]
            })
        } : nil
        textLayers += [shown, hidden]
        redrawn[ObjectIdentifier(new)] = data
        swapPage(index, with: new, geometry: copy, bounds: bounds)
        if let lines {
            OCR.store(lines, for: new)
            setRecognized(lines, page: index)
        }
        return angle
    }

    private func swapPage(_ index: Int, with new: PDFPage, geometry newCopy: PDFPage, bounds: [NSRect]) {
        guard let geometry, let old = pdf.page(at: index), let oldCopy = geometry.page(at: index) else { return }
        let annotations = old.annotations, oldBounds = annotations.map(\.bounds)
        for (a, r) in zip(annotations, bounds) {
            old.removeAnnotation(a)
            a.bounds = r
            new.addAnnotation(a)
        }
        pdf.removePage(at: index)
        pdf.insert(new, at: index)
        recognized[index] = nil
        looked.remove(index)
        shaped.remove(index)
        looked.remove(index)
        geometry.removePage(at: index)
        geometry.insert(newCopy, at: index)
        retarget(pdf.outlineRoot, from: old, to: new)
        undoManager?.registerUndo(withTarget: self) { $0.swapPage(index, with: old, geometry: oldCopy, bounds: oldBounds) }
        undoManager?.setActionName(L("校正歪斜"))
        windowControllers.forEach { ($0 as? ReaderController)?.pagesRotated() }
    }

    /// Table of contents entries point at page objects, so move them along.
    private func retarget(_ item: PDFOutline?, from old: PDFPage, to new: PDFPage) {
        guard let item else { return }
        if let d = item.destination, d.page === old { item.destination = PDFDestination(page: new, at: d.point) }
        for i in 0..<item.numberOfChildren { retarget(item.child(at: i), from: old, to: new) }
    }

    // MARK: - Annotation changes (all undoable, which also marks the file edited)

    func add(_ annotations: [(PDFAnnotation, PDFPage)], name: String) {
        guard !annotations.isEmpty else { return }
        annotations.forEach { sign($0.0); $0.1.addAnnotation($0.0) }
        undoManager?.registerUndo(withTarget: self) { $0.remove(annotations, name: name) }
        undoManager?.setActionName(name)
        changed()
    }

    func remove(_ annotations: [(PDFAnnotation, PDFPage)], name: String) {
        annotations.forEach { $0.1.removeAnnotation($0.0) }
        undoManager?.registerUndo(withTarget: self) { $0.add(annotations, name: name) }
        undoManager?.setActionName(name)
        changed()
    }

    func setText(_ text: String, of annotation: PDFAnnotation) {
        let old = annotation.contents ?? ""
        guard old != text else { return }
        annotation.contents = text
        undoManager?.registerUndo(withTarget: self) { $0.setText(old, of: annotation) }
        undoManager?.setActionName(L("编辑文字"))
        changed()
    }

    /// The author and date Preview shows next to each highlight and note.
    private func sign(_ a: PDFAnnotation) {
        if (a.userName ?? "").isEmpty { a.userName = NSFullUserName() }
        if a.modificationDate == nil { a.modificationDate = Date() }
    }

    private func changed() {
        windowControllers.forEach { ($0 as? ReaderController)?.annotationsChanged() }
    }
}
