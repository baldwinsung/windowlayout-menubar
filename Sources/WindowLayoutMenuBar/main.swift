// WindowLayoutMenuBar
// Created with assistance from Claude (https://claude.ai) by Anthropic.
// MIT License — see LICENSE file for details.

import Cocoa
import ServiceManagement

/// `--login-item on|off|status`: change or show Open at Login and exit.
/// install.sh and uninstall.sh use it, because only the app itself can
/// register its login item. Exits 0 if it ended up as asked.
func runLoginItemCommand() {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: "--login-item") else { return }
    let want = i + 1 < args.count ? args[i + 1] : "status"
    let service = SMAppService.mainApp
    var problem: Error?
    if want == "on" || want == "off" {
        // Registering right after unregistering can fail for a moment: retry.
        for attempt in 0..<5 {
            if attempt > 0 { sleep(1) }
            problem = nil
            if (service.status == .enabled) == (want == "on") { break }
            do {
                if want == "on" { try service.register() } else { try service.unregister() }
            } catch { problem = error }
        }
    }
    let enabled = service.status == .enabled
    print("Open at Login: \(enabled ? "on" : "off")")
    if let problem = problem { print(problem.localizedDescription) }
    exit(want == "status" || enabled == (want == "on") ? 0 : 1)
}

runLoginItemCommand()

let app = NSApplication.shared
let delegate = AppDelegate()
// `--summary`: print what Copy Summary copies, and exit.
if CommandLine.arguments.contains("--summary") {
    print(delegate.summary())
    exit(0)
}
app.delegate = delegate
app.run()
