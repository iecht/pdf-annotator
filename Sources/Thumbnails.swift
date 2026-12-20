import AppKit
import PDFKit

/// Page thumbnails laid out as Preview lays them out: as wide as the sidebar,
/// the page number below, the system selection
/// behind the current page.
/// (PDFThumbnailView draws some turned pages upside down.)
final class Thumbnails: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    static let pad: CGFloat = 6, label: CGFloat = 20, gap: CGFloat = 4
    private let pdfView: ReaderView
    private let file: PDFFile
    private let table = NSTableView()
    private var images = NSCache<NSString, NSImage>()
    private var width: CGFloat = 0
    private var following = false

    init(file: PDFFile, pdfView: ReaderView) {
        self.file = file
        self.pdfView = pdfView
        super.init(frame: .zero)
        images.countLimit = 80
        let column = NSTableColumn(identifier: .init("page"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .sourceList
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.allowsMultipleSelection = true
        table.delegate = self
        documentView = table
        hasVerticalScroller = true
        horizontalScrollElasticity = .none
        drawsBackground = false
        NotificationCenter.default.addObserver(self, selector: #selector(follow), name: .PDFViewPageChanged, object: pdfView)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Pages changed (annotations, rotation, order): draw them again.
    func reload() {
        images.removeAllObjects()
        table.reloadData()
        follow()
    }

    override func layout() {
        super.layout()
        // The system sizes the column: its style adds margins of its own.
        table.sizeLastColumnToFit()
        let now = table.tableColumns[0].width
        guard abs(now - width) > 0.5 else { return }
        width = now
        reload()
    }

    private func imageSize(_ row: Int) -> NSSize {
        guard let page = file.pdf.page(at: row) else { return NSSize(width: 10, height: 10) }
        var size = page.bounds(for: .cropBox).size
        if page.rotation % 180 != 0 { size = NSSize(width: size.height, height: size.width) }
        let w = max(40, width - 2 * Self.pad)
        return NSSize(width: w, height: (w * size.height / max(1, size.width)).rounded())
    }

    func numberOfRows(in tableView: NSTableView) -> Int { file.pdf.pageCount }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        imageSize(row).height + Self.pad + Self.label + Self.gap
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let page = file.pdf.page(at: row) else { return nil }
        let size = imageSize(row), pixels = window?.backingScaleFactor ?? 2
        let key = "\(row) \(Int(size.width)) \(page.rotation)" as NSString
        let image = images.object(forKey: key) ?? {
            let made = page.thumbnail(of: NSSize(width: size.width * pixels, height: size.height * pixels), for: .cropBox)
            made.size = size
            images.setObject(made, forKey: key)
            return made
        }()
        return ThumbnailCell(image: image, size: size, number: row + 1)
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        // With several pages picked, stay where the reader is.
        guard !following, table.selectedRowIndexes.count == 1, let page = file.pdf.page(at: table.selectedRow) else { return }
        pdfView.go(to: page)
    }

    /// The picked pages, while the list has the keyboard and several are picked.
    var pickedPages: [Int]? {
        guard !isHiddenOrHasHiddenAncestor, window?.firstResponder === table, table.selectedRowIndexes.count > 1 else { return nil }
        return Array(table.selectedRowIndexes)
    }

    /// Keeps the box on the page being read.
    @objc private func follow() {
        guard let page = pdfView.currentPage else { return }
        let row = file.pdf.index(for: page)
        // Do not undo a multiple selection by scrolling within or away from it.
        guard row >= 0, row < table.numberOfRows, !table.selectedRowIndexes.contains(row),
              table.selectedRowIndexes.count < 2 else { return }
        following = true
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        following = false
    }
}

private final class ThumbnailCell: NSTableCellView {
    private let number: NSTextField
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { number.textColor = backgroundStyle == .emphasized ? .white : .secondaryLabelColor }
    }

    init(image: NSImage, size: NSSize, number page: Int) {
        number = NSTextField(labelWithString: "\(page)")
        super.init(frame: .zero)
        let picture = NSImageView(image: image)
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.wantsLayer = true
        picture.layer?.cornerRadius = 4
        picture.layer?.masksToBounds = true
        picture.layer?.backgroundColor = NSColor.white.cgColor
        number.font = .systemFont(ofSize: 12)
        number.textColor = .secondaryLabelColor
        for v in [picture, number] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            picture.topAnchor.constraint(equalTo: topAnchor, constant: Thumbnails.pad),
            picture.centerXAnchor.constraint(equalTo: centerXAnchor),
            picture.widthAnchor.constraint(equalToConstant: size.width),
            picture.heightAnchor.constraint(equalToConstant: size.height),
            number.topAnchor.constraint(equalTo: picture.bottomAnchor, constant: 3),
            number.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}
