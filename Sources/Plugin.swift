import AppKit

/// The text recognition plugin: shipped inside the app, active only once the
/// user has installed it, and removable. The recognition engine itself
/// (PaddleOCR-VL) is a separate install.
enum Plugin {
    static let changed = Notification.Name("PluginChanged")
    static var folder: URL { OCR.plugin.deletingLastPathComponent() }
    private static var bundled: URL? { Bundle.main.resourceURL?.appendingPathComponent("Plugins/paddleocr-vl") }
    static var installed: Bool { OCR.installed }
    static var enabled: Bool {
        get { !UserDefaults.standard.bool(forKey: "ocrDisabled") }
        set {
            UserDefaults.standard.set(!newValue, forKey: "ocrDisabled")
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }
    static var active: Bool { installed && enabled }

    static func install() throws {
        guard let bundled else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: bundled, to: folder)
        enabled = true
    }

    /// To the Trash, so a changed or hand-made plugin is not lost.
    static func remove() throws {
        try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    static var engineFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PaddleOCR-VL")
    }
    static let engineGuide = URL(string: "https://www.paddleocr.ai/latest/en/version3.x/pipeline_usage/PaddleOCR-VL-Apple-Silicon.html")!

    static func engineStatus(_ done: @escaping (String) -> Void) {
        let found = FileManager.default.fileExists(atPath: engineFolder.appendingPathComponent("env.sh").path)
        var request = URLRequest(url: URL(string: "http://127.0.0.1:8111/health")!)
        request.timeoutInterval = 3
        URLSession.shared.dataTask(with: request) { _, response, _ in
            let running = (response as? HTTPURLResponse)?.statusCode == 200
            let text = running ? L("识别引擎：运行中") : found ? L("识别引擎：已安装，未运行") : L("识别引擎：未找到（需另行安装）")
            DispatchQueue.main.async { done(text) }
        }.resume()
    }
}
