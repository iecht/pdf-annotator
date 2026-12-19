import AppKit

/// A small floating window that follows a recognition run; the document stays usable.
final class ProgressPanel: NSPanel {
    private let title_ = NSTextField(labelWithString: L("正在识别文字…"))
    private let detail = NSTextField(labelWithString: L("正在载入模型…"))
    private let bar = NSProgressIndicator()
    private var stop: (() -> Void)?
    private var total = 1
    private var started: Date?

    init(total: Int, over parent: NSWindow?, stop: @escaping () -> Void) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 340, height: 112), styleMask: [.titled, .utilityWindow],
                   backing: .buffered, defer: false)
        self.total = total
        self.stop = stop
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = true
        title_.font = .systemFont(ofSize: 13, weight: .semibold)
        detail.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        detail.textColor = .secondaryLabelColor
        bar.isIndeterminate = true
        bar.maxValue = Double(total)
        bar.startAnimation(nil)
        let button = NSButton(title: L("停止识别"), target: self, action: #selector(pressed))
        for v in [title_, bar, detail, button] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            contentView!.addSubview(v)
        }
        let c = contentView!
        NSLayoutConstraint.activate([
            title_.topAnchor.constraint(equalTo: c.topAnchor, constant: 14),
            title_.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 18),
            bar.topAnchor.constraint(equalTo: title_.bottomAnchor, constant: 8),
            bar.leadingAnchor.constraint(equalTo: title_.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -18),
            detail.leadingAnchor.constraint(equalTo: title_.leadingAnchor),
            detail.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            button.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 10),
            button.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
        ])
        if let parent {
            setFrameOrigin(NSPoint(x: parent.frame.midX - frame.width / 2, y: parent.frame.midY))
        }
        orderFront(nil)
    }

    /// `done` pages of the total are finished.
    func update(_ done: Int) {
        bar.stopAnimation(nil)
        bar.isIndeterminate = false
        bar.doubleValue = Double(done)
        var text = String(format: L("已完成 %ld / %ld 页"), done, total)
        // The first page includes loading the model, so time from there.
        if let started, done > 1, done < total {
            let left = Date().timeIntervalSince(started) / Double(done - 1) * Double(total - done)
            text += " · " + String(format: L("约剩 %ld 分钟"), max(1, Int((left / 60).rounded())))
        }
        if started == nil { started = Date() }
        detail.stringValue = text
    }

    @objc private func pressed() { stop?() }
}
