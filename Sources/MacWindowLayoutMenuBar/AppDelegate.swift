// MacWindowLayoutMenuBar
// Created with assistance from Claude (https://claude.ai) by Anthropic.
// MIT License — see LICENSE file for details.

import Cocoa

/// One menu: Save Window Layout, when it was last saved, Quit.
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem!
    let store = LayoutStore.shared
    /// Accessibility calls block on the target app, so they run off the main thread.
    let axQueue = DispatchQueue(label: "MacWindowLayoutMenuBar.ax", qos: .userInitiated)

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let img = NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: "Window Layout") {
            img.isTemplate = true
            statusItem.button?.image = img
            statusItem.button?.imagePosition = .imageLeading
        } else {
            statusItem.button?.title = "🪟"
        }
        let menu = NSMenu()
        menu.delegate = self   // rebuilt each time it opens
        statusItem.menu = menu

        if !WindowManager.isTrusted { WindowManager.requestTrust() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let save = NSMenuItem(title: "Save Window Layout", action: #selector(saveLayout), keyEquivalent: "")
        save.target = self
        menu.addItem(save)

        let displays = Displays.current()
        let status: String
        if !WindowManager.isTrusted {
            status = "Needs Accessibility access"
        } else if let layout = store.layouts[Displays.configKey(displays)] {
            let f = RelativeDateTimeFormatter()
            f.unitsStyle = .full
            status = "\(layout.windows.count) windows saved \(f.localizedString(for: layout.updated, relativeTo: Date()))"
        } else {
            status = "Not saved yet for this display setup"
        }
        let info = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        info.attributedTitle = NSAttributedString(string: status, attributes: [
            .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor])
        info.isEnabled = false
        menu.addItem(info)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc func saveLayout() {
        guard WindowManager.isTrusted else { return askForAccess() }
        let displays = Displays.current()
        axQueue.async {
            let windows = WindowManager.capture(WindowManager.runningApps())
            DispatchQueue.main.async {
                self.store.save(windows, displays: displays)
                self.flash("✓ \(windows.count)")
            }
        }
    }

    func askForAccess() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Allow Accessibility access"
        alert.informativeText = """
            MacWindowLayoutMenuBar reads where other apps' windows are through the Accessibility API.

            Turn it on in System Settings → Privacy & Security → Accessibility. \
            If it is already on (after an update), remove it with − and add it again.
            """
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            WindowManager.requestTrust()
            WindowManager.openAccessibilitySettings()
        }
    }

    /// Briefly shows the result next to the icon.
    func flash(_ text: String) {
        statusItem.button?.title = " " + text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.statusItem.button?.title = ""
        }
    }
}
