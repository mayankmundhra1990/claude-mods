import AppKit

// Data directory: `--dir <path>` argument, else $AGENT_DOCK_DIR, else ~/.claude/task-panel.
func dataDir() -> URL {
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--dir"), i + 1 < args.count {
        return URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath)
    }
    if let e = ProcessInfo.processInfo.environment["AGENT_DOCK_DIR"], !e.isEmpty {
        return URL(fileURLWithPath: (e as NSString).expandingTildeInPath)
    }
    return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/task-panel")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var dock: DockController?
    func applicationDidFinishLaunching(_ n: Notification) {
        let d = DockController(dir: dataDir())
        dock = d
        d.start()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // no Dock icon, no menu bar (LSUIElement is also set in Info.plist)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
