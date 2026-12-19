import AppKit
import PDFKit

/// Thumbnails, table of contents, and the list of annotations.
final class Sidebar: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate,
                     NSTableViewDataSource, NSTableViewDelegate {
    private let pdfView: ReaderView
    private let file: PDFFile
    enum Mode: Int { case thumbnails, contents, marks }
    var mode = Mode.thumbnails { didSet { showMode() } }
    private let thumbnails = PDFThumbnailView()
    private let outline = NSOutlineView()
    private let table = NSTableView()
    private var pages: [NSView] = []
    private var marks: [(PDFAnnotation, PDFPage)] = []

    enum Grouping: Int, CaseIterable {
        case none, page, color, kind
        var title: String { [L("不分组"), L("按页面"), L("按颜色"), L("按类型")][rawValue] }
    }
    private var grouping = Grouping(rawValue: UserDefaults.standard.integer(forKey: "markGrouping")) ?? .none
    private var collapsed = Set<Int>()
    private enum Row {
        case group(key: Int, title: String, color: NSColor?, count: Int)
        case mark(Int)
    }
    private var rows: [Row] = []
    private let groupButton = NSPopUpButton(frame: .zero, pullsDown: true)

    private static let palette: [(String, NSColor)] = [
        (L("黄色"), .systemYellow), (L("绿色"), .systemGreen), (L("蓝色"), .systemTeal),
        (L("粉色"), .systemPink), (L("紫色"), .systemPurple), (L("红色"), .systemRed),
    ]
    private static func hue(_ c: NSColor) -> CGFloat { c.usingColorSpace(.sRGB)?.hueComponent ?? 0 }
    /// The palette entry closest in hue; pale note tints keep their hue.
    private static func colorIndex(_ c: NSColor) -> Int {
        let h = hue(c)
        func gap(_ i: Int) -> CGFloat { let d = abs(hue(palette[i].1) - h); return min(d, 1 - d) }
        return palette.indices.min { gap($0) < gap($1) }!
    }
    private static let kindNames = ["Highlight": L("高亮"), "Underline": L("下划线"), "StrikeOut": L("删除线"),
                                    "Text": L("批注"), "FreeText": L("批注")]

    private func buildRows() {
        guard grouping != .none else { rows = marks.indices.map(Row.mark); return }
        var groups: [Int: (title: String, color: NSColor?, items: [Int])] = [:]
        for (i, (a, page)) in marks.enumerated() {
            let key: Int, title: String, color: NSColor?
            switch grouping {
            case .page:
                key = file.pdf.index(for: page)
                (title, color) = (String(format: L("第 %ld 页"), key + 1), nil)
            case .color:
                key = Self.colorIndex(a.color)
                (title, color) = (Self.palette[key].0, Self.palette[key].1)
            default:
                let order = [L("高亮"), L("下划线"), L("删除线"), L("批注")]
                title = Self.kindNames[a.type ?? ""] ?? ""
                (key, color) = (order.firstIndex(of: title) ?? order.count, nil)
            }
            groups[key, default: (title, color, [])].items.append(i)
        }
        rows = groups.keys.sorted().flatMap { key -> [Row] in
            let g = groups[key]!
            let head = Row.group(key: key, title: g.title, color: g.color, count: g.items.count)
            return collapsed.contains(key) ? [head] : [head] + g.items.map(Row.mark)
        }
    }

    private func fillGroupMenu() {
        let menu = NSMenu()
        let face = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        face.image = NSImage(systemSymbolName: "line.3.horizontal.decrease", accessibilityDescription: L("分组方式"))
        menu.addItem(face)   // a pull-down shows its first item as the button
        for g in Grouping.allCases {
            let item = NSMenuItem(title: g.title, action: #selector(pickGrouping(_:)), keyEquivalent: "")
            item.target = self
            item.tag = g.rawValue
            item.state = g == grouping ? .on : .off
            menu.addItem(item)
        }
        groupButton.menu = menu
    }
    @objc private func pickGrouping(_ item: NSMenuItem) {
        grouping = Grouping(rawValue: item.tag) ?? .none
        UserDefaults.standard.set(grouping.rawValue, forKey: "markGrouping")
        collapsed = []
        fillGroupMenu()
        buildRows()
        table.reloadData()
    }
    /// Clicking a group title folds or unfolds it.
    @objc private func clickRow() {
        guard rows.indices.contains(table.clickedRow), case .group(let key, _, _, _) = rows[table.clickedRow] else { return }
        if collapsed.remove(key) == nil { collapsed.insert(key) }
        buildRows()
        table.reloadData()
    }

    init(file: PDFFile, pdfView: ReaderView) {
        self.file = file
        self.pdfView = pdfView
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        thumbnails.pdfView = pdfView
        thumbnails.thumbnailSize = NSSize(width: 110, height: 150)
        thumbnails.backgroundColor = .clear

        func scroll(_ list: NSTableView, rowHeight: CGFloat) -> NSScrollView {
            let column = NSTableColumn(identifier: .init("c"))
            list.addTableColumn(column)
            list.headerView = nil
            list.style = .sourceList
            list.backgroundColor = .clear
            list.rowHeight = rowHeight
            list.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
            let s = NSScrollView()
            s.documentView = list
            s.hasVerticalScroller = true
            s.drawsBackground = false
            return s
        }
        let outlineScroll = scroll(outline, rowHeight: 24)
        outline.outlineTableColumn = outline.tableColumns[0]
        outline.dataSource = self
        outline.delegate = self
        let markScroll = scroll(table, rowHeight: 53)
        table.style = .plain
        table.intercellSpacing = .zero
        table.dataSource = self
        table.delegate = self
        table.floatsGroupRows = true
        table.target = self
        table.action = #selector(clickRow)
        groupButton.isBordered = false
        groupButton.toolTip = L("分组方式")
        fillGroupMenu()

        // Preview puts a section title and a rule above the list.
        let marksPage = NSView()
        let header = NSTextField(labelWithString: L("高亮与批注"))
        header.font = .systemFont(ofSize: 13, weight: .semibold)
        header.textColor = .secondaryLabelColor
        header.lineBreakMode = .byTruncatingTail
        let rule = NSBox()
        rule.boxType = .separator
        for v in [header, groupButton, rule, markScroll] {
            v.translatesAutoresizingMaskIntoConstraints = false
            marksPage.addSubview(v)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: marksPage.topAnchor, constant: 2),
            header.leadingAnchor.constraint(equalTo: marksPage.leadingAnchor, constant: 15),
            header.trailingAnchor.constraint(lessThanOrEqualTo: groupButton.leadingAnchor, constant: -6),
            groupButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            groupButton.trailingAnchor.constraint(equalTo: marksPage.trailingAnchor, constant: -10),
            rule.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            rule.leadingAnchor.constraint(equalTo: marksPage.leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: marksPage.trailingAnchor),
            markScroll.topAnchor.constraint(equalTo: rule.bottomAnchor),
            markScroll.leadingAnchor.constraint(equalTo: marksPage.leadingAnchor),
            markScroll.trailingAnchor.constraint(equalTo: marksPage.trailingAnchor),
            markScroll.bottomAnchor.constraint(equalTo: marksPage.bottomAnchor),
        ])
        pages = [thumbnails, outlineScroll, marksPage]

        for v in pages {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate(pages.flatMap { [
            $0.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            $0.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            $0.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            $0.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ] })
        showMode()
        reload()
    }

    private func showMode() {
        for (i, page) in pages.enumerated() { page.isHidden = i != mode.rawValue }
    }

    func reload() {
        guard isViewLoaded else { return }
        // Like Preview: text markup and notes, not shapes; top to bottom.
        let kinds = ["Highlight", "Underline", "StrikeOut", "Text", "FreeText"]
        marks = (0..<file.pdf.pageCount).compactMap { file.pdf.page(at: $0) }.flatMap { page in
            page.annotations.filter { kinds.contains($0.type ?? "") }
                .sorted { ($1.bounds.maxY, $0.bounds.minX) < ($0.bounds.maxY, $1.bounds.minX) }
                .map { ($0, page) }
        }
        buildRows()
        table.reloadData()
        outline.reloadData()
        thumbnails.pdfView = nil
        thumbnails.pdfView = pdfView
    }

    private func label(_ title: String, _ subtitle: String? = nil) -> NSView {
        let text = NSTextField(labelWithString: title)
        text.lineBreakMode = .byTruncatingTail
        let stack = NSStackView(views: [text])
        if let subtitle {
            let small = NSTextField(labelWithString: subtitle)
            small.font = .preferredFont(forTextStyle: .caption1)
            small.textColor = .secondaryLabelColor
            stack.addArrangedSubview(small)
        }
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return stack
    }

    func numberOfRows(in tableView: NSTableView) -> Int { tableView === table ? rows.count : 0 }

    /// The words under a highlight, or the note's own text.
    private func body(_ annotation: PDFAnnotation, _ page: PDFPage) -> String {
        if annotation.type == "FreeText" { return Note.text(of: annotation) }
        if annotation.type == "Text" { return annotation.contents ?? "" }
        // Read from the undisplayed copy, line by line.
        guard let copy = file.geometry?.page(at: file.pdf.index(for: page)) else { return "" }
        let points = (annotation.quadrilateralPoints ?? []).map(\.pointValue)
        var rects = stride(from: 0, to: points.count - 3, by: 4).map { i -> NSRect in
            let quad = points[i..<i + 4]
            let xs = quad.map(\.x), ys = quad.map(\.y)
            return NSRect(x: annotation.bounds.minX + xs.min()!, y: annotation.bounds.minY + ys.min()!,
                          width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        }
        if rects.isEmpty { rects = [annotation.bounds] }
        let map = CharMap.of(copy)
        return rects.map { map.text(in: $0, of: copy).trimmingCharacters(in: .whitespacesAndNewlines) }.joined()
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .group(let key, let title, let color, let count):
            return GroupCell(title: title, color: color, count: count, folded: collapsed.contains(key))
        case .mark(let i):
            let (annotation, page) = marks[i]
            // Under a page title the first line names the kind instead.
            let first = grouping == .page ? Self.kindNames[annotation.type ?? ""] ?? ""
                : String(format: L("第 %ld 页"), file.pdf.index(for: page) + 1)
            return MarkCell(page: first, author: annotation.userName ?? "",
                            color: annotation.color.withAlphaComponent(1), text: body(annotation, page))
        }
    }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard case .mark(let i) = rows[row] else { return 28 }
        return MarkCell.height(of: body(marks[i].0, marks[i].1), width: tableView.bounds.width)
    }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .group = rows[row] { return true }
        return false
    }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        !self.tableView(tableView, isGroupRow: row)
    }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { MarkRow() }
    func tableViewColumnDidResize(_ notification: Notification) {
        guard (notification.object as? NSTableView) === table else { return }
        table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count))
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard (notification.object as? NSTableView) === table, rows.indices.contains(table.selectedRow),
              case .mark(let i) = rows[table.selectedRow] else { return }
        let (annotation, page) = marks[i]
        pdfView.go(to: annotation.bounds.insetBy(dx: 0, dy: -80), on: page)
        pdfView.reader?.selected = (annotation, page)
    }

    private func node(_ item: Any?) -> PDFOutline? { item as? PDFOutline ?? file.pdf.outlineRoot }
    func outlineView(_ v: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { node(item)?.numberOfChildren ?? 0 }
    func outlineView(_ v: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { node(item)!.child(at: index)! }
    func outlineView(_ v: NSOutlineView, isItemExpandable item: Any) -> Bool { (node(item)?.numberOfChildren ?? 0) > 0 }
    func outlineView(_ v: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? { label(node(item)?.label ?? "") }
    func outlineViewSelectionDidChange(_ notification: Notification) {
        if let d = (outline.item(atRow: outline.selectedRow) as? PDFOutline)?.destination { pdfView.go(to: d) }
    }
}

/// Selection drawn as Preview draws it: a soft rounded rectangle.
private final class MarkRow: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 0.5), xRadius: 8, yRadius: 8).fill()
    }
}

/// A foldable group title: chevron, optional color dot, name and count.
private final class GroupCell: NSView {
    init(title: String, color: NSColor?, count: Int, folded: Bool) {
        super.init(frame: .zero)
        let chevron = NSImageView(image: NSImage(systemSymbolName: folded ? "chevron.right" : "chevron.down",
                                                 accessibilityDescription: nil)!)
        chevron.symbolConfiguration = .init(pointSize: 9, weight: .semibold)
        chevron.contentTintColor = .tertiaryLabelColor
        let name = NSTextField(labelWithString: title)
        name.font = .systemFont(ofSize: 11, weight: .semibold)
        name.textColor = .secondaryLabelColor
        let number = NSTextField(labelWithString: "\(count)")
        number.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        number.textColor = .tertiaryLabelColor
        var views: [NSView] = [chevron]
        if let color {
            let dot = NSBox()
            dot.boxType = .custom
            dot.borderWidth = 0
            dot.cornerRadius = 4
            dot.fillColor = color.blended(withFraction: 0.2, of: .white) ?? color
            dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
            views.append(dot)
        }
        views.append(name)
        let stack = NSStackView(views: views)
        stack.spacing = 6
        for v in [stack, number] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            chevron.widthAnchor.constraint(equalToConstant: 10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            number.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            number.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Page and author on one line; below, a bar in the annotation's color and its text.
private final class MarkCell: NSView {
    private static let textFont = NSFont.systemFont(ofSize: 13)
    private static let lines = 3

    static func height(of text: String, width: CGFloat) -> CGFloat {
        let box = (text as NSString).boundingRect(with: NSSize(width: max(40, width - 44), height: 1000),
            options: [.usesLineFragmentOrigin], attributes: [.font: textFont])
        let line = ceil(textFont.ascender - textFont.descender + textFont.leading)
        return 36 + min(ceil(box.height), line * CGFloat(lines)).rounded(.up).clamped(atLeast: line)
    }

    init(page: String, author: String, color: NSColor, text: String) {
        super.init(frame: .zero)
        let pageLabel = NSTextField(labelWithString: page)
        pageLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        pageLabel.textColor = .secondaryLabelColor
        let authorLabel = NSTextField(labelWithString: author)
        authorLabel.font = .systemFont(ofSize: 11)
        authorLabel.textColor = .secondaryLabelColor
        authorLabel.lineBreakMode = .byTruncatingTail
        authorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let body = NSTextField(wrappingLabelWithString: text)
        body.isSelectable = false
        body.font = Self.textFont
        body.maximumNumberOfLines = Self.lines
        body.cell?.truncatesLastVisibleLine = true
        body.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bar = NSBox()
        bar.boxType = .custom
        bar.borderWidth = 0
        bar.cornerRadius = 1
        bar.fillColor = color

        for v in [pageLabel, authorLabel, body, bar] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            pageLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            pageLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            authorLabel.firstBaselineAnchor.constraint(equalTo: pageLabel.firstBaselineAnchor),
            authorLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            authorLabel.leadingAnchor.constraint(greaterThanOrEqualTo: pageLabel.trailingAnchor, constant: 8),
            body.topAnchor.constraint(equalTo: pageLabel.bottomAnchor, constant: 3),
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            bar.widthAnchor.constraint(equalToConstant: 2),
            bar.topAnchor.constraint(equalTo: body.topAnchor),
            bar.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

private extension CGFloat {
    func clamped(atLeast low: CGFloat) -> CGFloat { Swift.max(self, low) }
}
