import AppKit
import PDFKit

final class ReaderController: NSWindowController, NSToolbarDelegate, NSSearchFieldDelegate,
                              NSMenuItemValidation {
    unowned let file: PDFFile
    let pdfView = ReaderView()
    private let split = EasySplit()
    private let sidebar: Sidebar
    private var tools: NSToolbarItemGroup?
    private var highlighter: NSMenuToolbarItem?
    private var sizePopup: NSPopUpButton?
    private var sideItem: NSSplitViewItem!
    private var search: NSSearchToolbarItem?
    private var matches: [TextSpan] = []
    private var match = 0
    private var editing: (old: PDFAnnotation?, page: PDFPage, topLeft: NSPoint, editor: NoteEditor)?
    private var job: OCR.Job?
    private let inspector = TextInspector()
    private var textItem: NSSplitViewItem!
    private var panel: ProgressPanel?
    private var status: String?
    var selected: (PDFAnnotation, PDFPage)? {
        didSet { if let note = selected?.0, Note.isOurs(note) { showNoteSize(Note.size(of: note)) } }
    }

    private static let colors: [(String, NSColor)] = [
        (L("黄色"), .systemYellow), (L("绿色"), .systemGreen), (L("蓝色"), .systemTeal),
        (L("粉色"), .systemPink), (L("紫色"), .systemPurple), (L("红色"), .systemRed),
    ]

    init(file: PDFFile) {
        self.file = file
        sidebar = Sidebar(file: file, pdfView: pdfView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1150, height: 860),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        pdfView.reader = self
        pdfView.keepAnnotationsSharp()
        pdfView.pageOverlayViewProvider = pdfView
        pdfView.document = file.pdf
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous

        let content = NSViewController()
        content.view = pdfView
        let side = NSSplitViewItem(sidebarWithViewController: sidebar)
        side.minimumThickness = 190
        side.maximumThickness = 340
        side.allowsFullHeightLayout = true
        split.addSplitViewItem(side)
        sideItem = side
        split.addSplitViewItem(NSSplitViewItem(viewController: content))
        textItem = NSSplitViewItem(inspectorWithViewController: inspector)
        textItem.minimumThickness = 240
        textItem.maximumThickness = 420
        textItem.isCollapsed = true
        split.addSplitViewItem(textItem)
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1150, height: 860))
        window.minSize = NSSize(width: 760, height: 480)
        window.tabbingMode = .preferred

        let toolbar = NSToolbar(identifier: "reader")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        fitFirstPage()
        window.center()

        NotificationCenter.default.addObserver(self, selector: #selector(updateSubtitle),
                                               name: .PDFViewPageChanged, object: pdfView)
        NotificationCenter.default.addObserver(self, selector: #selector(showPageText),
                                               name: .PDFViewPageChanged, object: pdfView)
        NotificationCenter.default.addObserver(self, selector: #selector(showPageText), name: Plugin.changed, object: nil)
        updateSubtitle()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The zoom at which an inch of paper is an inch of screen, as Preview's
    /// Actual Size has it.
    private static func actualScale(on screen: NSScreen) -> CGFloat {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return 1 }
        let inches = CGDisplayScreenSize(id).width / 25.4
        return inches > 0 ? screen.frame.width / inches / 72 : 1
    }

    /// PDFView opens scrolled a little past the top, under the toolbar.
    private func showTop(of page: PDFPage) {
        guard let window, let document = pdfView.documentView else { return }
        window.layoutIfNeeded()
        let shown = pdfView.convert(page.bounds(for: .cropBox), from: page)
        let free = pdfView.convert(window.contentLayoutRect, from: nil)
        let off = shown.maxY - (free.maxY - pdfView.pageBreakMargins.top * pdfView.scaleFactor)
        let move = document.convert(NSPoint(x: 0, y: off), from: pdfView).y - document.convert(.zero, from: pdfView).y
        var origin = document.visibleRect.origin
        origin.y += move
        document.scroll(origin)
    }

    /// Opens just large enough for the whole first page at actual size, or at
    /// the largest size at which it fits on the screen.
    private func fitFirstPage() {
        guard let window, let page = file.pdf.page(at: 0), let screen = window.screen ?? .main else { return }
        var size = page.bounds(for: .cropBox).size
        if page.rotation % 180 != 0 { size = NSSize(width: size.height, height: size.width) }
        window.layoutIfNeeded()
        let around = pdfView.pageBreakMargins
        let bar = window.frame.height - window.contentLayoutRect.height
        let side = sideItem.isCollapsed ? 0 : sidebar.view.frame.width + 1
        let tall = size.height + around.top + around.bottom
        let wide = size.width + around.left + around.right
        let actual = Self.actualScale(on: screen)
        let scale = min(actual, (screen.visibleFrame.height - bar) / tall, (screen.visibleFrame.width - side) / wide)
        window.setContentSize(NSSize(width: max(window.minSize.width, (side + wide * scale).rounded(.up)),
                                     height: max(window.minSize.height, (bar + tall * scale).rounded(.up))))
        DispatchQueue.main.async { [weak self] in self?.showTop(of: page) }
    }

    @objc private func updateSubtitle() {
        if let status { window?.subtitle = status; return }
        guard let page = pdfView.currentPage else { return }
        window?.subtitle = String(format: L("第 %ld 页，共 %ld 页"), file.pdf.index(for: page) + 1, file.pdf.pageCount)
    }

    // MARK: - Text recognition

    @objc private func showPageText() {
        guard !textItem.isCollapsed, let page = pdfView.currentPage else { return }
        let index = file.pdf.index(for: page)
        inspector.show(page: index, text: file.pageText(index))
    }

    @objc func togglePageText(_ s: Any?) {
        guard let window else { return }
        let opening = textItem.isCollapsed
        let pageWidth = pdfView.frame.width
        textItem.isCollapsed.toggle()
        window.layoutIfNeeded()
        // Widen or narrow the window so that the page keeps its size, as far
        // as the screen allows.
        var frame = window.frame
        if opening {
            frame.size.width += max(0, pageWidth - pdfView.frame.width)
        } else {
            frame.size.width -= max(0, pdfView.frame.width - pageWidth)
        }
        if let room = window.screen?.visibleFrame {
            frame.size.width = min(frame.width, room.width)
            frame.origin.x = max(room.minX, min(frame.minX, room.maxX - frame.width))
        }
        window.setFrame(frame, display: true)
        showPageText()
    }

    /// Every page that has words, one section per page.
    func markdown() -> String? {
        let pages = (0..<file.pdf.pageCount).compactMap { i -> String? in
            guard let text = file.pageText(i), !text.isEmpty else { return nil }
            // Two trailing spaces keep the line breaks.
            return "## " + String(format: L("第 %ld 页"), i + 1) + "\n\n" + text.replacingOccurrences(of: "\n", with: "  \n")
        }
        return pages.isEmpty ? nil : "# \(file.displayName ?? "PDF")\n\n" + pages.joined(separator: "\n\n") + "\n"
    }

    @objc func exportText(_ s: Any?) {
        guard let window else { return }
        guard let text = markdown() else { return tell(L("没有可导出的文字"), L("请先识别文字。")) }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ((file.displayName ?? "PDF") as NSString).deletingPathExtension + ".md"
        panel.beginSheetModal(for: window) { answer in
            guard answer == .OK, let url = panel.url else { return }
            do { try text.write(to: url, atomically: true, encoding: .utf8) }
            catch { NSAlert(error: error).beginSheetModal(for: window) }
        }
    }

    /// Shows `text` in place of the page number; nil brings the page number back.
    private func show(status text: String?) {
        status = text
        updateSubtitle()
    }

    /// Called when a drag lands on a page without any text.
    func suggestRecognition(page index: Int) {
        guard job == nil, let page = file.geometry?.page(at: index), OCR.needsText(page) else { return }
        show(status: L("这一页未识别文字：按字形选取；“插件 → 文字识别”可识别内容"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            if self?.job == nil { self?.show(status: nil) }
        }
    }

    @objc func recognizePage(_ s: Any?) { recognize(targetPages) }
    @objc func recognizeAll(_ s: Any?) { recognize(Array(0..<file.pdf.pageCount)) }
    @objc func straightenPage(_ s: Any?) { straighten(targetPages) }
    @objc func straightenAll(_ s: Any?) { straighten(Array(0..<file.pdf.pageCount)) }

    private func straighten(_ indexes: [Int]) {
        commitNote()
        guard job == nil, file.pdf.allowsDocumentChanges, !file.pdf.isEncrypted else { return }
        let back = pdfView.currentPage.map { file.pdf.index(for: $0) }
        pdfView.spans = []
        pdfView.found = []
        matches = []
        let angles = indexes.compactMap { file.straighten(page: $0) }
        if let back, let page = file.pdf.page(at: back) { pdfView.go(to: page) }
        let text: String
        if angles.isEmpty { text = L("没有发现明显的歪斜") }
        else if indexes.count == 1 { text = String(format: L("已校正 %.1f°（可撤销）"), Double(abs(angles[0]))) }
        else { text = String(format: L("已校正 %ld 页（可撤销）"), angles.count) }
        show(status: text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.job == nil { self?.show(status: nil) }
        }
    }

    @objc func cancelRecognition(_ s: Any?) {
        job?.cancel()
        job = nil
        panel?.close()
        panel = nil
        show(status: nil)
    }

    private func recognize(_ indexes: [Int]) {
        guard job == nil, let geometry = file.geometry else { return }
        indexes.forEach { file.loadText(page: $0) }
        let pages = indexes.filter { i in geometry.page(at: i).map(OCR.needsText) ?? false }
        if pages.isEmpty { return tell(L("不需要识别"), L("这些页面已经可以选取文字。")) }
        guard Plugin.active else { return SettingsWindow.shared.show(plugins: true) }
        panel = ProgressPanel(total: pages.count, over: window) { [weak self] in self?.cancelRecognition(nil) }
        recognize(batches: pages[...], done: 0, empty: 0)
    }

    /// Ten pages per plugin run, so that rendering them never stalls the window.
    private func recognize(batches rest: ArraySlice<Int>, done: Int, empty: Int) {
        // Images come from the shown pages: a geometry page may hold only text.
        let images = rest.prefix(10).compactMap { i in file.pdf.page(at: i).map { (index: i, page: $0) } }
        var done = done, empty = empty
        let job = OCR.Job()
        self.job = job
        job.start(images, found: { [weak self] index, lines in
            guard let self, self.job === job, let page = self.file.pdf.page(at: index) else { return }
            done += 1
            if lines.isEmpty { empty += 1 } else {
                OCR.store(lines, for: page)
                self.file.setRecognized(lines, page: index)
                self.sidebar.reload()
                self.showPageText()
            }
            self.panel?.update(done)
        }, done: { [weak self] failure in
            guard let self, self.job === job else { return }
            let left = rest.dropFirst(10)
            if failure == nil && !left.isEmpty { return self.recognize(batches: left, done: done, empty: empty) }
            self.cancelRecognition(nil)
            if let failure { self.tell(L("文字识别失败"), failure) }
            else if empty > 0 { self.tell(L("识别完成"), String(format: L("有 %ld 页没有识别到文字。"), empty)) }
        })
    }

    private func tell(_ title: String, _ detail: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.beginSheetModal(for: window)
    }

    func documentReloaded() {
        cancelRecognition(nil)
        pdfView.document = file.pdf
        selected = nil
        pdfView.spans = []
        pdfView.found = []
        matches = []
        sidebar.reload()
    }

    func annotationsChanged() {
        selected = nil
        pdfView.needsDisplay = true
        pdfView.redrawOverlays()
        sidebar.reload()
    }

    func pagesRotated() {
        commitNote()
        pdfView.layoutDocumentView()
        annotationsChanged()
    }

    // MARK: - Rotation

    private var allPages: [PDFPage] { (0..<file.pdf.pageCount).compactMap { file.pdf.page(at: $0) } }
    private func rotate(_ pages: [PDFPage], by degrees: Int) {
        commitNote()
        file.rotate(pages, by: degrees)
    }
    /// The pages picked in the sidebar, else the one being read.
    private var targetPages: [Int] {
        sidebar.pickedPages ?? [pdfView.currentPage].compactMap { $0 }.map { file.pdf.index(for: $0) }
    }
    @objc func rotateLeft(_ s: Any?) { rotate(targetPages.compactMap { file.pdf.page(at: $0) }, by: -90) }
    @objc func rotateRight(_ s: Any?) { rotate(targetPages.compactMap { file.pdf.page(at: $0) }, by: 90) }
    @objc func rotateAllLeft(_ s: Any?) { rotate(allPages, by: -90) }
    @objc func rotateAllRight(_ s: Any?) { rotate(allPages, by: 90) }

    // MARK: - Sidebar and page layout

    private func showSidebar(_ mode: Sidebar.Mode) {
        sidebar.mode = mode
        sideItem.animator().isCollapsed = false
    }
    @objc func showThumbnails(_ s: Any?) { showSidebar(.thumbnails) }
    @objc func showContents(_ s: Any?) { showSidebar(.contents) }
    @objc func showMarks(_ s: Any?) { showSidebar(.marks) }
    @objc func toggleSide(_ s: Any?) { sideItem.animator().isCollapsed.toggle() }

    private func display(_ mode: PDFDisplayMode) {
        commitNote()
        let page = pdfView.currentPage
        pdfView.displayMode = mode
        pdfView.autoScales = true
        if let page { pdfView.go(to: page) }
    }
    @objc func continuousScroll(_ s: Any?) { display(.singlePageContinuous) }
    @objc func singlePage(_ s: Any?) { display(.singlePage) }
    @objc func twoPages(_ s: Any?) { display(.twoUp) }

    private func viewMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ image: String, _ action: Selector) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.image = symbol(image, title)
            Self.showImage(entry)
            menu.addItem(entry)
        }
        add(L("隐藏边栏"), "sidebar.left", #selector(toggleSide(_:)))
        add(L("缩略图"), "square.grid.2x2", #selector(showThumbnails(_:)))
        add(L("目录"), "list.bullet", #selector(showContents(_:)))
        add(L("高亮与批注"), "highlighter", #selector(showMarks(_:)))
        menu.addItem(.separator())
        add(L("连续滚动"), "arrow.up.and.down.text.horizontal", #selector(continuousScroll(_:)))
        add(L("单页"), "doc", #selector(singlePage(_:)))
        add(L("双页"), "book.pages", #selector(twoPages(_:)))
        return menu
    }

    // MARK: - Annotating

    private func mark(_ type: PDFAnnotationSubtype, _ name: String) {
        guard file.pdf.allowsCommenting, !pdfView.spans.isEmpty else { return }
        let color = type == .highlight ? pdfView.color.withAlphaComponent(0.6) : NSColor.systemRed
        file.add(Markup.annotations(for: pdfView.spans, in: file.pdf, type: type, color: color), name: name)
        pdfView.spans = []
    }
    @objc func highlightSelection(_ sender: Any?) { mark(.highlight, L("高亮")) }
    @objc func underlineSelection(_ sender: Any?) { mark(.underline, L("下划线")) }
    @objc func strikeSelection(_ sender: Any?) { mark(.strikeOut, L("删除线")) }

    func addNote(at point: NSPoint, on page: PDFPage) {
        // The click lands on the first line of text.
        beginNote(nil, on: page, topLeft: Note.shift(point, right: -4, down: -10, rotation: page.rotation))
    }

    func editNote(_ note: PDFAnnotation, on page: PDFPage) {
        beginNote(note, on: page, topLeft: Note.topLeft(of: note.bounds, rotation: page.rotation))
    }

    /// Redraws a note with another fold state or color.
    func setNote(_ note: PDFAnnotation, on page: PDFPage, expanded: Bool, color: NSColor? = nil) {
        let new = Note.annotation(Note.text(of: note), topLeft: Note.topLeft(of: note.bounds, rotation: page.rotation),
                                  color: color ?? note.color, size: Note.size(of: note), rotation: page.rotation,
                                  expanded: expanded)
        new.userName = note.userName
        file.replace(note, with: new, on: page)
        selected = (new, page)
    }

    /// The color submenu of a note; each entry carries the tint to apply.
    func noteColorItem(for note: PDFAnnotation, target: AnyObject, action: Selector) -> NSMenuItem {
        func rgb(_ c: NSColor) -> [Int] {
            let s = c.usingColorSpace(.sRGB) ?? c
            return [s.redComponent, s.greenComponent, s.blueComponent].map { Int(($0 * 50).rounded()) }
        }
        let item = NSMenuItem(title: L("颜色"), action: nil, keyEquivalent: "")
        let menu = NSMenu()
        for (name, color) in Self.colors {
            let entry = menu.addItem(withTitle: name, action: action, keyEquivalent: "")
            entry.target = target
            entry.representedObject = Note.tint(color)
            entry.state = rgb(Note.tint(color)) == rgb(note.color) ? .on : .off
            entry.image = Self.swatch(color)
            Self.showImage(entry)
        }
        item.submenu = menu
        return item
    }

    private func beginNote(_ old: PDFAnnotation?, on page: PDFPage, topLeft: NSPoint) {
        commitNote()
        guard file.pdf.allowsCommenting, let host = pdfView.documentView else { return }
        // The document view is already zoomed, so measure how large a page
        // point is in its coordinates; scaleFactor would apply the zoom twice.
        let scale = host.convert(pdfView.convert(NSRect(x: 0, y: 0, width: 100, height: 100), from: page), from: pdfView).width / 100
        let anchor = host.convert(pdfView.convert(topLeft, from: page), from: pdfView)
        let full = old.map(Note.text(of:)) ?? ""
        let points = old.map { $0.type == "FreeText" ? Note.size(of: $0) : Note.size } ?? Note.size
        let size = Note.fit(full.isEmpty ? L("输入批注") : full, points)
        let frame = NSRect(x: anchor.x, y: host.isFlipped ? anchor.y : anchor.y - size.height * scale,
                           width: size.width * scale, height: size.height * scale)
        let editor = NoteEditor(frame: frame)
        editor.pointSize = points
        editor.scale = scale
        showNoteSize(points)
        editor.textColor = .black
        editor.insertionPointColor = .black
        editor.backgroundColor = old?.type == "FreeText" ? old!.color : Note.tint(pdfView.color)
        editor.isRichText = false
        editor.allowsUndo = true
        editor.string = full
        editor.finish = { [weak self] in self?.commitNote() }
        old?.shouldDisplay = false
        pdfView.needsDisplay = true
        pdfView.redrawOverlays()
        host.addSubview(editor)
        editor.restyle()
        window?.makeFirstResponder(editor)
        editing = (old, page, topLeft, editor)
    }

    /// Turns what is being typed into the annotation. Safe to call at any time.
    func commitNote() {
        guard let e = editing else { return }
        editing = nil
        let text = e.editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let color = e.editor.backgroundColor
        e.editor.removeFromSuperview()
        window?.makeFirstResponder(pdfView)
        e.old?.shouldDisplay = true
        pdfView.needsDisplay = true
        pdfView.redrawOverlays()
        if let old = e.old {
            if old.type != "FreeText" { return file.setText(text, of: old) }
            if text == Note.text(of: old) && e.editor.pointSize == Note.size(of: old) { return }
            if text.isEmpty { return file.remove([(old, e.page)], name: L("删除批注")) }
            file.replace(old, with: Note.annotation(text, topLeft: e.topLeft, color: color, size: e.editor.pointSize, rotation: e.page.rotation,
                                                       expanded: Note.isExpanded(old)), on: e.page)
        } else if !text.isEmpty {
            file.add([(Note.annotation(text, topLeft: e.topLeft, color: color, size: e.editor.pointSize, rotation: e.page.rotation), e.page)], name: L("批注"))
        }
    }

    @objc func deleteAnnotation(_ sender: Any?) {
        if let picked = sidebar.focusedSelection { file.remove(picked, name: L("删除标注")) }
        else if let selected { file.remove([selected], name: L("删除标注")) }
    }

    private static let groupTools: [Tool] = [.select, .note, .ink]

    private func use(_ tool: Tool) {
        commitNote()
        pdfView.tool = tool
        tools?.selectedIndex = Self.groupTools.firstIndex(of: tool) ?? -1
        styleHighlighter()
    }
    @objc func useSelect(_ s: Any?) { use(.select) }
    @objc func useHighlighter(_ s: Any?) { use(.highlight); highlightSelection(nil) }
    @objc func useNote(_ s: Any?) { use(.note) }
    @objc func useInk(_ s: Any?) { use(.ink) }
    @objc private func toolChanged(_ group: NSToolbarItemGroup) {
        use(Self.groupTools.indices.contains(group.selectedIndex) ? Self.groupTools[group.selectedIndex] : .select)
    }
    /// The button toggles, like the highlighter in Preview.
    @objc private func toggleHighlighter(_ s: Any?) {
        if !pdfView.spans.isEmpty { highlightSelection(nil) }
        pdfView.tool == .highlight ? use(.select) : use(.highlight)
    }
    @objc private func pickColor(_ item: NSMenuItem) {
        pdfView.color = Self.colors[item.tag].1
        // With a note or shape tool active the colour is for that tool.
        if pdfView.tool == .note || pdfView.tool == .ink { styleHighlighter() } else { useHighlighter(nil) }
    }

    /// A colored dot from the system symbol, kept in its own color in menus.
    private static func swatch(_ color: NSColor) -> NSImage {
        let soft = color.usingColorSpace(.sRGB)?.blended(withFraction: 0.2, of: .white) ?? color
        let image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(paletteColors: [soft]))!
        image.isTemplate = false
        return image
    }

    /// macOS 27 hides menu images unless an item asks to keep its own.
    private static func showImage(_ item: NSMenuItem) {
        if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
    }

    private func styleHighlighter() {
        guard let highlighter else { return }
        let active = pdfView.tool == .highlight
        highlighter.image = symbol("highlighter", L("荧光笔"))
            .withSymbolConfiguration(.init(paletteColors: [active ? .black : pdfView.color]))
        highlighter.style = active ? .prominent : .plain
        highlighter.backgroundTintColor = active ? pdfView.color : nil
    }

    // MARK: - Note size

    private func showNoteSize(_ size: CGFloat) {
        sizePopup?.selectItem(at: Note.sizes.firstIndex(of: size) ?? -1)
    }

    @objc private func pickSize(_ popup: NSPopUpButton) {
        guard Note.sizes.indices.contains(popup.indexOfSelectedItem) else { return }
        let size = Note.sizes[popup.indexOfSelectedItem]
        Note.size = size
        if let editor = editing?.editor {
            editor.pointSize = size
            editor.restyle()
            window?.makeFirstResponder(editor)
        } else if let (note, page) = selected, Note.isOurs(note) {
            file.replace(note, with: Note.annotation(Note.text(of: note), topLeft: Note.topLeft(of: note.bounds, rotation: page.rotation),
                                                     color: note.color, size: size, rotation: page.rotation,
                                                     expanded: Note.isExpanded(note)), on: page)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(deleteAnnotation(_:)): return selected != nil || sidebar.focusedSelection != nil
        case #selector(recognizePage(_:)), #selector(recognizeAll(_:)): return job == nil && Plugin.active
        case #selector(togglePageText(_:)): item.title = textItem.isCollapsed ? L("显示本页文字") : L("隐藏本页文字")
        case #selector(straightenPage(_:)), #selector(straightenAll(_:)): return job == nil && !file.pdf.isEncrypted
        case #selector(cancelRecognition(_:)): return job != nil
        case #selector(highlightSelection(_:)), #selector(underlineSelection(_:)), #selector(strikeSelection(_:)):
            return !pdfView.spans.isEmpty
        case #selector(pickColor(_:)):
            item.state = pdfView.color == Self.colors[item.tag].1 ? .on : .off
        case #selector(toggleSide(_:)): item.title = sideItem.isCollapsed ? L("显示边栏") : L("隐藏边栏")
        case #selector(showThumbnails(_:)): item.state = !sideItem.isCollapsed && sidebar.mode == .thumbnails ? .on : .off
        case #selector(showContents(_:)): item.state = !sideItem.isCollapsed && sidebar.mode == .contents ? .on : .off
        case #selector(showMarks(_:)): item.state = !sideItem.isCollapsed && sidebar.mode == .marks ? .on : .off
        case #selector(continuousScroll(_:)): item.state = pdfView.displayMode == .singlePageContinuous ? .on : .off
        case #selector(singlePage(_:)): item.state = pdfView.displayMode == .singlePage ? .on : .off
        case #selector(twoPages(_:)): item.state = pdfView.displayMode == .twoUp ? .on : .off
        default: break
        }
        return true
    }

    // MARK: - View and search

    @objc func zoomIn(_ s: Any?) { pdfView.zoomIn(s) }
    @objc func zoomOut(_ s: Any?) { pdfView.zoomOut(s) }
    @objc func actualSize(_ s: Any?) {
        guard let screen = window?.screen ?? .main else { return }
        pdfView.scaleFactor = Self.actualScale(on: screen)
    }
    @objc func zoomToFit(_ s: Any?) { pdfView.autoScales = true }
    @objc func focusSearch(_ s: Any?) { search?.beginSearchInteraction() }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField, let geometry = file.geometry else { return }
        if !field.stringValue.isEmpty { (0..<geometry.pageCount).forEach { file.loadText(page: $0) } }
        let found = field.stringValue.isEmpty ? [] : geometry.findString(field.stringValue, withOptions: .caseInsensitive)
        matches = found.compactMap { selection in
            selection.pages.first.flatMap { TextSpan(selection, on: $0, index: geometry.index(for: $0)) }
        }
        pdfView.found = matches
        match = -1
        show(1)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        show(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1)
        return true
    }
    private func show(_ step: Int) {
        guard !matches.isEmpty else { return }
        match = (match + step + matches.count) % matches.count
        let span = matches[match]
        if let page = file.pdf.page(at: span.page) { pdfView.go(to: span.rects[0].insetBy(dx: 0, dy: -80), on: page) }
        pdfView.spans = [span]
    }
    @objc func findNext(_ s: Any?) { show(1) }
    @objc func findPrevious(_ s: Any?) { show(-1) }

    // MARK: - Toolbar

    private enum ID {
        static let view = NSToolbarItem.Identifier("view")
        static let rotate = NSToolbarItem.Identifier("rotate")
        static let zoom = NSToolbarItem.Identifier("zoom")
        static let tools = NSToolbarItem.Identifier("tools")
        static let highlighter = NSToolbarItem.Identifier("highlighter")
        static let size = NSToolbarItem.Identifier("noteSize")
        static let search = NSToolbarItem.Identifier("search")
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [ID.view, .sidebarTrackingSeparator, ID.zoom, ID.rotate, .flexibleSpace, ID.tools, ID.highlighter, .space, ID.size, .space, ID.search]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    private func symbol(_ name: String, _ label: String) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: label)!
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case ID.view:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.label = L("显示")
            item.toolTip = L("显示")
            item.image = symbol("sidebar.left", L("显示"))
            item.showsIndicator = true
            item.menu = viewMenu()
            return item
        case ID.rotate:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = L("向左旋转")
            item.toolTip = L("向左旋转")
            item.image = symbol("rotate.left", L("向左旋转"))
            item.isBordered = true
            item.target = self
            item.action = #selector(rotateLeft(_:))
            return item
        case ID.zoom:
            let group = NSToolbarItemGroup(itemIdentifier: id,
                images: [symbol("minus.magnifyingglass", L("缩小")), symbol("plus.magnifyingglass", L("放大"))],
                selectionMode: .momentary, labels: [L("缩小"), L("放大")], target: self, action: #selector(zoomGroup(_:)))
            group.label = L("缩放")
            return group
        case ID.tools:
            let names = [L("选取"), L("批注"), L("形状")]
            let images = ["cursorarrow", "note.text", "square.on.circle"]
            let group = NSToolbarItemGroup(itemIdentifier: id,
                images: zip(images, names).map { symbol($0, $1) },
                selectionMode: .selectOne, labels: names, target: self, action: #selector(toolChanged(_:)))
            zip(group.subitems, names).forEach { $0.toolTip = $1 }
            group.label = L("工具")
            group.selectedIndex = 0
            tools = group
            return group
        case ID.highlighter:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.label = L("荧光笔")
            item.toolTip = L("荧光笔")
            item.target = self
            item.action = #selector(toggleHighlighter(_:))
            item.showsIndicator = true
            let menu = NSMenu()
            for (i, (name, color)) in Self.colors.enumerated() {
                let entry = NSMenuItem(title: name, action: #selector(pickColor(_:)), keyEquivalent: "")
                entry.target = self
                entry.tag = i
                entry.image = Self.swatch(color)
                Self.showImage(entry)
                menu.addItem(entry)
            }
            menu.addItem(.separator())
            for (title, image, action) in [(L("下划线"), "underline", #selector(underlineSelection(_:))),
                                           (L("删除线"), "strikethrough", #selector(strikeSelection(_:)))] {
                let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
                entry.target = self
                entry.image = symbol(image, title)
                Self.showImage(entry)
                menu.addItem(entry)
            }
            item.menu = menu
            highlighter = item
            styleHighlighter()
            return item
        case ID.size:
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.addItems(withTitles: Note.sizes.map { "\(Int($0)) pt" })
            popup.isBordered = false
            popup.target = self
            popup.action = #selector(pickSize(_:))
            sizePopup = popup
            showNoteSize(Note.size)
            let item = NSToolbarItem(itemIdentifier: id)
            item.view = popup
            item.label = L("批注字号")
            item.toolTip = L("批注字号")
            return item
        case ID.search:
            let item = NSSearchToolbarItem(itemIdentifier: id)
            item.searchField.delegate = self
            item.searchField.placeholderString = L("搜索")
            item.preferredWidthForSearchField = 180
            search = item
            return item
        default:
            return nil
        }
    }
    @objc private func zoomGroup(_ group: NSToolbarItemGroup) {
        group.selectedIndex == 0 ? pdfView.zoomOut(nil) : pdfView.zoomIn(nil)
    }
}

/// The sidebar's edge, easier to catch than the system's few points.
private final class EasySplit: NSSplitViewController {
    override func splitView(_ splitView: NSSplitView, effectiveRect proposed: NSRect, forDrawnRect drawn: NSRect,
                            ofDividerAt index: Int) -> NSRect {
        super.splitView(splitView, effectiveRect: proposed, forDrawnRect: drawn, ofDividerAt: index)
            .union(drawn.insetBy(dx: -7, dy: 0))
    }
}
