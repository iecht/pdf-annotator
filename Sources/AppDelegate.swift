import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
    }
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        // Nothing opened by Finder: offer the open panel.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if NSDocumentController.shared.documents.isEmpty { NSDocumentController.shared.openDocument(nil) }
        }
    }
    @objc func showSettings(_ sender: Any?) { SettingsWindow.shared.show(plugins: false) }
    @objc func showPlugins(_ sender: Any?) { SettingsWindow.shared.show(plugins: true) }
    @objc func openBackups(_ sender: Any?) { NSWorkspace.shared.open(PDFFile.backupDirectory) }
}
