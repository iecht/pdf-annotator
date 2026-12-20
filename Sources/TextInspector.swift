import AppKit

/// The words of the page being read, in the window's inspector column.
final class TextInspector: NSViewController {
    private let heading = NSTextField(labelWithString: "")
    private let note = NSTextField(wrappingLabelWithString: "")
    private let recognize = NSButton(title: L("识别本页文字"), target: nil, action: #selector(ReaderController.recognizePage(_:)))
    private let copyAll = NSButton(title: L("拷贝全部"), target: nil, action: nil)
    private let scroll = NSTextView.scrollableTextView()
    private var textView: NSTextView { scroll.documentView as! NSTextView }

    override func loadView() {
        view = NSView()
        heading.font = .systemFont(ofSize: 11, weight: .semibold)
        heading.textColor = .secondaryLabelColor
        note.textColor = .secondaryLabelColor
        note.alignment = .center
        copyAll.bezelStyle = .accessoryBarAction
        copyAll.target = self
        copyAll.action = #selector(copyText)
        textView.isEditable = false
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 13)
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.usesFindBar = true
        scroll.drawsBackground = false
        for v in [heading, copyAll, scroll, note, recognize] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        let top = view.safeAreaLayoutGuide.topAnchor
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: top, constant: 8),
            heading.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            copyAll.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
            copyAll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            note.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -20),
            note.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            note.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            recognize.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 12),
            recognize.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])
    }

    func show(page: Int, text: String?) {
        loadViewIfNeeded()
        heading.stringValue = String(format: L("第 %ld 页"), page + 1)
        if textView.string != text ?? "" {
            textView.string = text ?? ""
            textView.textColor = .labelColor
            textView.scroll(.zero)
        }
        scroll.isHidden = text == nil
        copyAll.isHidden = text == nil
        note.isHidden = text != nil
        recognize.isHidden = text != nil || !Plugin.active
        note.stringValue = Plugin.active ? L("这一页还没有识别出的文字。")
            : L("这一页没有文字。在“设置 → 插件”中安装并启用文字识别。")
    }

    @objc private func copyText() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(textView.string, forType: .string)
    }
}
