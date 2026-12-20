import AppKit

enum Preferences {
    /// Stored inverted so that backups are on until someone turns them off.
    static var backup: Bool {
        get { !UserDefaults.standard.bool(forKey: "backupDisabled") }
        set { UserDefaults.standard.set(!newValue, forKey: "backupDisabled") }
    }
}

/// Settings in the system's toolbar-tab form.
final class SettingsWindow: NSWindowController {
    static let shared = SettingsWindow()
    private let tabs = NSTabViewController()

    private init() {
        tabs.tabStyle = .toolbar
        for (title, symbol, pane) in [(L("通用"), "gearshape", GeneralPane() as NSViewController),
                                      (L("插件"), "puzzlepiece.extension", PluginPane())] {
            pane.title = title
            let item = NSTabViewItem(viewController: pane)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        super.init(window: window)
        window.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(plugins: Bool) {
        if plugins { tabs.selectedTabViewItemIndex = 1 }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}

private func pane(_ views: [NSView]) -> NSView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 22, right: 24)
    stack.widthAnchor.constraint(equalToConstant: 460).isActive = true
    return stack
}

private func small(_ label: NSTextField) -> NSTextField {
    label.font = .systemFont(ofSize: 11)
    label.textColor = .secondaryLabelColor
    return label
}

/// Keeps the settings window as tall as the pane being shown, title bar in place.
private class Pane: NSViewController {
    override func viewDidAppear() {
        super.viewDidAppear()
        guard let window = view.window else { return }
        let size = view.fittingSize
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        // frameRect leaves the toolbar out.
        frame.size.height += window.frame.height - window.frameRect(forContentRect: window.contentLayoutRect).height
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true, animate: window.isVisible)
    }
}

private final class PluginPane: Pane {
    private let toggle = NSSwitch()
    private let state = NSTextField(labelWithString: "")
    private let engine = NSTextField(labelWithString: "")
    private let install = NSButton(title: "", target: nil, action: nil)

    override func loadView() {
        let name = NSTextField(labelWithString: L("文字识别"))
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        let about = NSTextField(wrappingLabelWithString: L("识别扫描页上的文字，之后可以选取、搜索和高亮。在本机运行。"))
        about.preferredMaxLayoutWidth = 412
        toggle.target = self
        toggle.action = #selector(toggled)
        install.target = self
        install.action = #selector(installOrRemove)
        let header = NSStackView(views: [name, NSView(), toggle])
        header.widthAnchor.constraint(equalToConstant: 412).isActive = true
        let guide = NSButton(title: L("引擎安装说明"), target: self, action: #selector(openGuide))
        view = pane([header, about, small(state), small(engine), NSStackView(views: [install, guide])])
    }
    override func viewWillAppear() {
        super.viewWillAppear()
        refresh()
    }
    private func refresh() {
        toggle.state = Plugin.active ? .on : .off
        toggle.isEnabled = Plugin.installed
        state.stringValue = Plugin.installed ? L("插件：已安装") : L("插件：未安装")
        install.title = Plugin.installed ? L("移除插件…") : L("安装插件")
        Plugin.engineStatus { [weak self] in self?.engine.stringValue = $0 }
    }
    @objc private func toggled() { Plugin.enabled = toggle.state == .on; refresh() }
    @objc private func openGuide() { NSWorkspace.shared.open(Plugin.engineGuide) }
    @objc private func installOrRemove() {
        guard let window = view.window else { return }
        if !Plugin.installed {
            do { try Plugin.install() } catch { NSAlert(error: error).beginSheetModal(for: window) }
            return refresh()
        }
        let alert = NSAlert()
        alert.messageText = L("把文字识别插件移到废纸篓？")
        alert.informativeText = L("已识别的文字和识别引擎会保留。")
        alert.addButton(withTitle: L("移到废纸篓"))
        alert.addButton(withTitle: L("取消"))
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .alertFirstButtonReturn else { return }
            do { try Plugin.remove() } catch { NSAlert(error: error).runModal() }
            self?.refresh()
        }
    }
}

private final class GeneralPane: Pane {
    private let toggle = NSButton(checkboxWithTitle: L("首次覆盖存储前备份原文件"), target: nil, action: nil)
    private let usage = NSTextField(labelWithString: "")
    private let clear = NSButton(title: L("清除备份…"), target: nil, action: nil)

    override func loadView() {
        toggle.target = self
        toggle.action = #selector(toggled)
        clear.target = self
        clear.action = #selector(askToClear)
        let open = NSButton(title: L("打开备份文件夹"), target: self, action: #selector(openFolder))
        view = pane([toggle, small(usage), NSStackView(views: [open, clear])])
    }
    override func viewWillAppear() {
        super.viewWillAppear()
        refresh()
    }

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
        guard let window = view.window else { return }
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
