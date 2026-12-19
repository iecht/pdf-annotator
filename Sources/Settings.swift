import AppKit

enum Preferences {
    /// Stored inverted so that backups are on until someone turns them off.
    static var backup: Bool {
        get { !UserDefaults.standard.bool(forKey: "backupDisabled") }
        set { UserDefaults.standard.set(!newValue, forKey: "backupDisabled") }
    }
}

final class SettingsWindow: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindow()
    private let toggle = NSButton(checkboxWithTitle: L("首次覆盖存储前备份原文件"), target: nil, action: nil)
    private let usage = NSTextField(labelWithString: "")
    private let clear = NSButton(title: L("清除备份…"), target: nil, action: nil)

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 150), styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = L("设置")
        super.init(window: window)
        window.delegate = self
        toggle.target = self
        toggle.action = #selector(toggled)
        clear.target = self
        clear.action = #selector(askToClear)
        usage.font = .systemFont(ofSize: 11)
        usage.textColor = .secondaryLabelColor
        let open = NSButton(title: L("打开备份文件夹"), target: self, action: #selector(openFolder))
        let buttons = NSStackView(views: [open, clear])
        let stack = NSStackView(views: [toggle, usage, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        window.contentView!.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 22),
            stack.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: window.contentView!.trailingAnchor, constant: -24),
        ])
        window.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func showWindow(_ sender: Any?) {
        refresh()
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
    }
    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    /// Only the PDF copies this app made.
    private var backups: [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: PDFFile.backupDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return all.filter { $0.pathExtension.lowercased() == "pdf" }
    }
    private func refresh() {
        toggle.state = Preferences.backup ? .on : .off
        let files = backups
        let bytes = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        usage.stringValue = String(format: L("现有备份 %ld 个，共 %@"), files.count,
                                   ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
        clear.isEnabled = !files.isEmpty
    }
    @objc private func toggled() { Preferences.backup = toggle.state == .on }
    @objc private func openFolder() { NSWorkspace.shared.open(PDFFile.backupDirectory) }
    @objc private func askToClear() {
        guard let window else { return }
        let files = backups
        let alert = NSAlert()
        alert.messageText = String(format: L("把 %ld 个备份移到废纸篓？"), files.count)
        alert.informativeText = L("清倒废纸篓之前仍可以找回。")
        alert.addButton(withTitle: L("移到废纸篓"))
        alert.addButton(withTitle: L("取消"))
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .alertFirstButtonReturn else { return }
            files.forEach { try? FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
            self?.refresh()
        }
    }
}
