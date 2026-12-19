import AppKit
import PDFKit

/// Thumbnails, table of contents, and the list of annotations.
final class Sidebar: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private let pdfView: ReaderView
    private let file: PDFFile
    enum Mode: Int { case thumbnails, contents, marks }
    var mode = Mode.thumbnails { didSet { showMode() } }
    private lazy var thumbnails = Thumbnails(file: file, pdfView: pdfView)
    private let outline = NSOutlineView()
    private let list = NSOutlineView()
    private var pages: [NSView] = []
    private var marks: [(PDFAnnotation, PDFPage)] = []

    enum Grouping: Int, CaseIterable {
        case none, page, color, kind
        var title: String { [L("不分组"), L("按页面"), L("按颜色"), L("按类型")][rawValue] }
    }
    private var grouping = Grouping(rawValue: UserDefaults.standard.integer(forKey: "markGrouping")) ?? .none
    private var collapsed = Set<Int>()
    /// An entry of the list: a group title with its entries, or one annotation.
    private final class Node {
        let key: Int, title: String, color: NSColor?, mark: Int
        var children: [Node] = []
        init(mark: Int) { (key, title, color, self.mark) = (0, "", nil, mark) }
        init(key: Int, title: String, color: NSColor?, children: [Node]) {
            (self.key, self.title, self.color, mark) = (key, title, color, -1)
            self.children = children
        }
    }
    private var rows: [Node] = []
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
        guard grouping != .none else { rows = marks.indices.map(Node.init(mark:)); return }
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
        rows = groups.keys.sorted().map { key in
            let g = groups[key]!
            return Node(key: key, title: g.title, color: g.color, children: g.items.map(Node.init(mark:)))
        }
    }

    private func showRows() {
        buildRows()
        list.reloadData()
        rows.filter { !$0.children.isEmpty && !collapsed.contains($0.key) }.forEach { list.expandItem($0) }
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
        showRows()
    }
    init(file: PDFFile, pdfView: ReaderView) {
        self.file = file
        self.pdfView = pdfView
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        func scroll(_ list: NSOutlineView, rowHeight: CGFloat) -> NSScrollView {
            let column = NSTableColumn(identifier: .init("c"))
            list.addTableColumn(column)
            list.outlineTableColumn = column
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
        outline.dataSource = self
        outline.delegate = self
        let markScroll = scroll(list, rowHeight: 53)
        list.intercellSpacing = .zero
        list.indentationPerLevel = 0
        list.dataSource = self
        list.delegate = self
        list.floatsGroupRows = true
        list.allowsMultipleSelection = true
        let context = NSMenu()
        context.addItem(withTitle: L("删除"), action: #selector(deleteFromMenu), keyEquivalent: "").target = self
        list.menu = context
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
        showRows()
        outline.reloadData()
        thumbnails.reload()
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

    /// The words under a highlight, or the note's own text.
    private func body(_ annotation: PDFAnnotation, _ page: PDFPage) -> String {
        if annotation.type == "FreeText" { return Note.text(of: annotation) }
        if annotation.type == "Text" { return annotation.contents ?? "" }
        // Read from the undisplayed copy, line by line.
        file.loadText(page: file.pdf.index(for: page))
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
        let text = rects.map { ShapeText.readable(map.text(in: $0, of: copy)) }.joined()
        return text.isEmpty ? L("未识别文字") : text
    }

    private func cell(for node: Node) -> NSView {
        if node.mark < 0 { return GroupCell(title: node.title, color: node.color, count: node.children.count) }
        let (annotation, page) = marks[node.mark]
        // Under a page title the first line names the kind instead.
        let first = grouping == .page ? Self.kindNames[annotation.type ?? ""] ?? ""
            : String(format: L("第 %ld 页"), file.pdf.index(for: page) + 1)
        return MarkCell(page: first, author: annotation.userName ?? "",
                        color: annotation.color.withAlphaComponent(1), text: body(annotation, page))
    }

    private func annotations(in indexes: IndexSet) -> [(PDFAnnotation, PDFPage)] {
        indexes.compactMap { i in
            guard let node = list.item(atRow: i) as? Node, node.mark >= 0 else { return nil }
            return marks[node.mark]
        }
    }
    var pickedPages: [Int]? { mode == .thumbnails ? thumbnails.pickedPages : nil }
    /// The picked list entries, while the list has the keyboard.
    var focusedSelection: [(PDFAnnotation, PDFPage)]? {
        guard mode == .marks, view.window?.firstResponder === list else { return nil }
        let picked = annotations(in: list.selectedRowIndexes)
        return picked.isEmpty ? nil : picked
    }
    /// A right click acts on the whole selection if it lands inside it.
    @objc private func deleteFromMenu() {
        let row = list.clickedRow
        let picked = annotations(in: list.selectedRowIndexes.contains(row) ? list.selectedRowIndexes : [row])
        if !picked.isEmpty { file.remove(picked, name: L("删除标注")) }
    }

    // MARK: - Both outlines: table of contents and the annotation list

    private func node(_ item: Any?) -> PDFOutline? { item as? PDFOutline ?? file.pdf.outlineRoot }
    func outlineView(_ v: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if v === list { return (item as? Node)?.children.count ?? rows.count }
        return node(item)?.numberOfChildren ?? 0
    }
    func outlineView(_ v: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if v === list { return (item as? Node)?.children[index] ?? rows[index] }
        return node(item)!.child(at: index)!
    }
    func outlineView(_ v: NSOutlineView, isItemExpandable item: Any) -> Bool {
        if let entry = item as? Node { return !entry.children.isEmpty }
        return (node(item)?.numberOfChildren ?? 0) > 0
    }
    func outlineView(_ v: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        if let entry = item as? Node { return cell(for: entry) }
        return label(node(item)?.label ?? "")
    }
    func outlineView(_ v: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        guard let entry = item as? Node else { return 24 }
        if entry.mark < 0 { return 28 }
        let (annotation, page) = marks[entry.mark]
        return MarkCell.height(of: body(annotation, page), width: v.bounds.width)
    }
    func outlineView(_ v: NSOutlineView, isGroupItem item: Any) -> Bool { ((item as? Node)?.mark ?? 0) < 0 }
    func outlineView(_ v: NSOutlineView, shouldSelectItem item: Any) -> Bool { ((item as? Node)?.mark ?? 0) >= 0 }
    func outlineViewItemDidCollapse(_ n: Notification) {
        if let entry = n.userInfo?["NSObject"] as? Node { collapsed.insert(entry.key) }
    }
    func outlineViewItemDidExpand(_ n: Notification) {
        if let entry = n.userInfo?["NSObject"] as? Node { collapsed.remove(entry.key) }
    }
    func outlineViewColumnDidResize(_ n: Notification) {
        guard (n.object as? NSOutlineView) === list else { return }
        list.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<list.numberOfRows))
    }
    func outlineViewSelectionDidChange(_ n: Notification) {
        guard (n.object as? NSOutlineView) === list else {
            if let d = (outline.item(atRow: outline.selectedRow) as? PDFOutline)?.destination { pdfView.go(to: d) }
            return
        }
        // With several rows picked, stay where the reader is.
        guard list.selectedRowIndexes.count == 1, let entry = list.item(atRow: list.selectedRow) as? Node, entry.mark >= 0 else { return }
        let (annotation, page) = marks[entry.mark]
        pdfView.go(to: annotation.bounds.insetBy(dx: 0, dy: -80), on: page)
        pdfView.reader?.selected = (annotation, page)
    }
}

/// A group title: optional color dot, name and count.
private final class GroupCell: NSTableCellView {
    init(title: String, color: NSColor?, count: Int) {
        super.init(frame: .zero)
        let name = NSTextField(labelWithString: title)
        name.font = .systemFont(ofSize: 11, weight: .semibold)
        name.textColor = .secondaryLabelColor
        let number = NSTextField(labelWithString: "\(count)")
        number.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        number.textColor = .tertiaryLabelColor
        var views: [NSView] = []
        if let color {
            let dot = NSImageView(image: NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)!)
            dot.symbolConfiguration = .init(pointSize: 8, weight: .regular)
            dot.contentTintColor = color.blended(withFraction: 0.2, of: .white) ?? color
            views.append(dot)
        }
        views += [name, number]
        let stack = NSStackView(views: views)
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Page and author on one line; below, a bar in the annotation's color and its text.
private final class MarkCell: NSTableCellView {
    private static let textFont = NSFont.systemFont(ofSize: 13)
    private static let lines = 3

    static func height(of text: String, width: CGFloat) -> CGFloat {
        let box = (text as NSString).boundingRect(with: NSSize(width: max(40, width - 48), height: 1000),
            options: [.usesLineFragmentOrigin], attributes: [.font: textFont])
        let line = ceil(textFont.ascender - textFont.descender + textFont.leading)
        return 36 + min(ceil(box.height), line * CGFloat(lines)).rounded(.up).clamped(atLeast: line)
    }

    private var bar: NSBox?
    private var barColor = NSColor.clear
    /// On the blue selection the text turns white by itself; the bar does not.
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { bar?.fillColor = backgroundStyle == .emphasized ? NSColor.white.withAlphaComponent(0.55) : barColor }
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
        self.bar = bar
        barColor = color

        for v in [pageLabel, authorLabel, body, bar] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            pageLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            pageLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            authorLabel.firstBaselineAnchor.constraint(equalTo: pageLabel.firstBaselineAnchor),
            authorLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            authorLabel.leadingAnchor.constraint(greaterThanOrEqualTo: pageLabel.trailingAnchor, constant: 8),
            body.topAnchor.constraint(equalTo: pageLabel.bottomAnchor, constant: 3),
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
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
