// MacWindowLayoutMenuBar
// Created with assistance from Claude (https://claude.ai) by Anthropic.
// MIT License — see LICENSE file for details.

import Cocoa
import ServiceManagement

/// One menu: Save / Restore Window Layout, their status, Preferences, Help, Quit.
/// With Restore at Login on, logging in reopens the saved apps and puts their windows back.
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem!
    let store = LayoutStore.shared
    /// Accessibility calls block on the target app, so they run off the main thread.
    let axQueue = DispatchQueue(label: "MacWindowLayoutMenuBar.ax", qos: .userInitiated)
    /// The menu is rebuilt on every open, so keep the title, not the item
    /// (an NSMenuItem can only be in one menu at a time).
    var updateTitle = "Check for Updates…"
    var pendingRelease: Updater.Release?
    static let repoURL = "https://github.com/baldwinsung/windowlayout-menubar"
    var lastRestore: String?
    var restoring = false

    let kRestoreAtLogin = "restore_at_login"
    let kLoginItemSetUp = "login_item_set_up"

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let img = NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: "Window Layout") {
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
        // Screen Recording only lets macOS share the titles of windows on
        // other Spaces; nothing is captured. Asked once, like Accessibility.
        // Ask once ever; afterwards only the menu item offers it.
        if !UserDefaults.standard.bool(forKey: "screen_recording_asked") {
            UserDefaults.standard.set(true, forKey: "screen_recording_asked")
            if !WindowManager.canReadAllTitles { WindowManager.requestTitleAccess() }
        }

        // Restoring at login needs the app to open at login: switch that on
        // once, on first launch. The user can still turn it off in Preferences.
        let d = UserDefaults.standard
        d.register(defaults: [kRestoreAtLogin: true])
        if !d.bool(forKey: kLoginItemSetUp) {
            d.set(true, forKey: kLoginItemSetUp)
            try? SMAppService.mainApp.register()
        }
        if d.bool(forKey: kRestoreAtLogin) && WindowManager.launchedAtLogin() {
            restoreLayout(reason: "at login", interval: 2, deadline: 90, settlePasses: 2)
        }

        // Quiet update check shortly after launch: only retitles the
        // Help menu item if a newer release exists.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.runUpdateCheck(quiet: true) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let save = NSMenuItem(title: "Save Window Layout", action: #selector(saveLayout), keyEquivalent: "")
        save.target = self
        menu.addItem(save)

        let restore = NSMenuItem(title: "Restore Window Layout", action: #selector(restoreNow), keyEquivalent: "")
        restore.target = self
        restore.isEnabled = store.layouts[Displays.configKey(Displays.current())] != nil && !restoring
        menu.addItem(restore)

        if WindowManager.isTrusted && !WindowManager.canReadAllTitles {
            let titles = NSMenuItem(title: "⚠️  Allow Screen Recording for Window Titles…", action: #selector(askForTitleAccess), keyEquivalent: "")
            titles.target = self
            titles.toolTip = "Without it, windows on other Spaces are saved without their titles."
            menu.addItem(titles)
        }

        let displays = Displays.current()
        let status: String
        if !WindowManager.isTrusted {
            status = "Needs Accessibility access"
        } else if let layout = store.layouts[Displays.configKey(displays)] {
            let f = RelativeDateTimeFormatter()
            f.unitsStyle = .full
            let desktops = Set(layout.windows.compactMap(\.spaceID)).count
            let on = desktops > 1 ? " on \(desktops) desktops" : ""
            status = "\(layout.windows.count) windows\(on) saved \(f.localizedString(for: layout.updated, relativeTo: Date()))"
        } else {
            status = "Not saved yet for this display setup"
        }
        let info = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        info.attributedTitle = NSAttributedString(string: status, attributes: [
            .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor])
        info.isEnabled = false
        menu.addItem(info)
        if let last = restoring ? "Restoring…" : lastRestore {
            let r = NSMenuItem(title: last, action: nil, keyEquivalent: "")
            r.attributedTitle = NSAttributedString(string: last, attributes: [
                .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor])
            r.isEnabled = false
            menu.addItem(r)
        }

        menu.addItem(.separator())

        // Preferences submenu
        let prefsMenu = NSMenu()
        let login = NSMenuItem(title: "Open at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        prefsMenu.addItem(login)
        let atLogin = NSMenuItem(title: "Restore at Login", action: #selector(toggleRestoreAtLogin), keyEquivalent: "")
        atLogin.target = self
        atLogin.state = UserDefaults.standard.bool(forKey: kRestoreAtLogin) ? .on : .off
        atLogin.toolTip = "When you log in, reopen the saved apps and put their windows back. Needs Open at Login."
        prefsMenu.addItem(atLogin)
        let prefsItem = NSMenuItem(title: "Preferences", action: nil, keyEquivalent: "")
        prefsItem.submenu = prefsMenu
        menu.addItem(prefsItem)

        // Help submenu
        let helpMenu = NSMenu()
        let about = NSMenuItem(title: "About MacWindowLayoutMenuBar", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        helpMenu.addItem(about)
        let update = NSMenuItem(title: updateTitle, action: #selector(checkForUpdates), keyEquivalent: "")
        update.target = self
        helpMenu.addItem(update)
        helpMenu.addItem(.separator())
        let github = NSMenuItem(title: "GitHub: baldwinsung", action: #selector(openGitHub), keyEquivalent: "")
        github.target = self
        helpMenu.addItem(github)
        let helpItem = NSMenuItem(title: "Help", action: nil, keyEquivalent: "")
        helpItem.submenu = helpMenu
        menu.addItem(helpItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc func saveLayout() {
        guard WindowManager.isTrusted else { return askForAccess() }
        let displays = Displays.current()
        axQueue.async {
            let windows = WindowManager.captureAllSpaces()
            DispatchQueue.main.async {
                self.store.save(windows, displays: displays)
                self.flash("✓ \(windows.count)")
            }
        }
    }

    // MARK: - Restore

    @objc func restoreNow() {
        guard WindowManager.isTrusted else { return askForAccess() }
        restoreLayout(reason: nil, interval: 1, deadline: 20, settlePasses: 1)
    }

    /// Opens saved apps that aren't running, then places windows in passes
    /// every `interval` seconds until every app's windows are in place or
    /// `deadline` seconds have gone by (apps take a while to open their
    /// windows). The menu shows the running total after each pass.
    func restoreLayout(reason: String?, interval: Double, deadline: Double, settlePasses: Int) {
        guard WindowManager.isTrusted, !restoring,
              let layout = store.layouts[Displays.configKey(Displays.current())] else {
            if reason == nil { lastRestore = "No saved layout for this display setup" }
            return
        }
        restoring = true
        let run = RestoreRun(layout, settlePasses: settlePasses)
        WindowManager.launchMissingApps(run)
        let start = Date()

        func pass() {
            axQueue.async {
                let elapsed = Date().timeIntervalSince(start)
                // Leave time after opening new windows for a pass to place them.
                WindowManager.restorePass(run, canOpen: elapsed < deadline - 3 * interval)
                let result = run.total
                let done = run.finished || elapsed + interval > deadline
                DispatchQueue.main.async {
                    let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
                    self.lastRestore = "Restored\(reason.map { " \($0)" } ?? "") \(time): \(result.summary)"
                    if done {
                        self.restoring = false
                        if result.moved > 0 { self.flash("↺ \(result.moved)") }
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + interval) { pass() }
                    }
                }
            }
        }
        pass()
    }

    @objc func toggleRestoreAtLogin() {
        let d = UserDefaults.standard
        let on = !d.bool(forKey: kRestoreAtLogin)
        d.set(on, forKey: kRestoreAtLogin)
        if on && SMAppService.mainApp.status != .enabled {
            try? SMAppService.mainApp.register()   // it can only restore at login if it opens at login
        }
    }

    func askForAccess() {
        bringToFront()
        let alert = NSAlert()
        alert.window.level = .floating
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

    /// macOS applies a new Screen Recording grant only after the app relaunches.
    @objc func askForTitleAccess() {
        bringToFront()
        let alert = NSAlert()
        alert.window.level = .floating
        alert.messageText = "Allow Screen Recording for window titles"
        alert.informativeText = """
            macOS only shares the titles of windows on other Spaces with apps that have Screen Recording \
            permission. MacWindowLayoutMenuBar never captures your screen; without it, those windows are \
            still saved, just untitled.

            Turn on MacWindowLayoutMenuBar in System Settings → Privacy & Security → Screen Recording, \
            then choose Quit & Reopen.
            """
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Quit & Reopen")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            WindowManager.requestTitleAccess()
            WindowManager.openScreenRecordingSettings()
        case .alertSecondButtonReturn:
            relaunch()
        default:
            break
        }
    }

    func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1 && open \"$0\"", Bundle.main.bundlePath]
        try? task.run()   // detached: survives terminate
        NSApp.terminate(nil)
    }

    // MARK: - Preferences

    @objc func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showAlert("Open at Login", message: "Could not update Login Items:\n\(error.localizedDescription)")
        }
    }

    // MARK: - Help

    /// Standard macOS About panel (icon, version, build, copyright from the
    /// bundle) plus credits.
    @objc func showAbout() {
        let body = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let bold = NSFont.boldSystemFont(ofSize: NSFont.smallSystemFontSize)
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.paragraphSpacing = 4
        let credits = NSMutableAttributedString()
        func add(_ text: String, font: NSFont, link: String? = nil) {
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: para,
                                                        .foregroundColor: NSColor.labelColor]
            if let link = link, let url = URL(string: link) { attrs[.link] = url }
            credits.append(NSAttributedString(string: text, attributes: attrs))
        }
        add("Saves where your windows are on every Space (Desktop), and puts them back: on demand, or when you log in (reopening the saved apps).\n\n", font: body)
        add("Permissions\n", font: bold)
        add("Accessibility, to read and move other apps' windows. Screen Recording, only so macOS shares the titles of windows on other Spaces (the screen is never captured).\n\n", font: body)
        add("Privacy\n", font: bold)
        add("No analytics or telemetry. Layouts (app names, window titles, positions) are kept only in ~/Library/Application Support/MacWindowLayoutMenuBar. The only network use is the update check against GitHub.\n\n", font: body)
        add("Source code (MIT License)", font: body, link: AppDelegate.repoURL)
        add("\nRequires macOS 13 or later.", font: body)
        bringToFront()   // menu-bar app: bring the panel to the front
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    @objc func openGitHub() {
        if let url = URL(string: "https://github.com/baldwinsung") { NSWorkspace.shared.open(url) }
    }

    @objc func checkForUpdates() {
        if let rel = pendingRelease { offerUpdate(rel) } else { runUpdateCheck(quiet: false) }
    }

    func runUpdateCheck(quiet: Bool) {
        if !quiet { updateTitle = "Checking for Updates…" }
        Updater.latest { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch result {
                case .success(let rel) where rel.build > Updater.currentBuild:
                    self.pendingRelease = rel
                    self.updateTitle = "⬆︎ Update to \(rel.displayVersion)…"
                    if !quiet { self.offerUpdate(rel) }
                case .success:
                    self.updateTitle = "Check for Updates…"
                    if !quiet { self.showAlert("You're up to date", message: "MacWindowLayoutMenuBar \(Updater.currentDisplayVersion) is the latest version.") }
                case .failure(let err):
                    self.updateTitle = "Check for Updates…"
                    if !quiet { self.showAlert("Update check failed", message: err.localizedDescription) }
                }
            }
        }
    }

    func offerUpdate(_ rel: Updater.Release) {
        bringToFront()
        let alert = NSAlert()
        alert.window.level = .floating
        alert.messageText = "MacWindowLayoutMenuBar \(rel.displayVersion) is available"
        alert.informativeText = "You have \(Updater.currentDisplayVersion).\n\n\(rel.notes)\n\nInstalling quits the app, replaces it in /Applications and reopens it. Saved layouts are kept. macOS will ask for Accessibility access again."
        alert.addButton(withTitle: "Install & Relaunch")
        alert.addButton(withTitle: "Release Notes")
        alert.addButton(withTitle: "Later")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            updateTitle = "Downloading \(rel.displayVersion)…"
            Updater.install(rel) { [weak self] err in
                guard let err = err else { return }
                DispatchQueue.main.async {
                    self?.updateTitle = "⬆︎ Update to \(rel.displayVersion)…"
                    self?.showAlert("Update failed", message: err.localizedDescription)
                }
            }
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(rel.pageURL)
        default:
            break
        }
    }

    func showAlert(_ title: String, message: String) {
        bringToFront()
        let alert = NSAlert()
        alert.window.level = .floating
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    // MARK: - Helpers

    /// A menu bar (accessory) app isn't active, so its alerts can open behind
    /// other windows. macOS 14 changed activation; use the matching call.
    func bringToFront() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// Briefly shows the result next to the icon.
    func flash(_ text: String) {
        statusItem.button?.title = " " + text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            self?.statusItem.button?.title = ""
        }
    }
}
