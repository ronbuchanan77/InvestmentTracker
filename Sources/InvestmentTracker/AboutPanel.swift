import AppKit

/// The standard About window, showing the build number and build date after the version:
/// "Version 1.2.0 (57), 27 Dec 2026". The build scripts stamp both into Info.plist.
enum AboutPanel {
    @MainActor
    static func show() {
        var options: [NSApplication.AboutPanelOptionKey: Any] = [:]
        let info = Bundle.main.infoDictionary ?? [:]
        // A build made without the scripts has no date, so it keeps the window's own version line.
        if let version = info["CFBundleShortVersionString"] as? String,
           let build = info["CFBundleVersion"] as? String,
           let date = info["BuildDate"] as? String, !date.isEmpty {
            options[.applicationVersion] = "\(version) (\(build)), \(date)"
            options[.version] = "" // already in the line above
        }
        NSApp.orderFrontStandardAboutPanel(options: options)
    }
}
