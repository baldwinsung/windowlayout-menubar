// MacWindowLayoutMenuBar
// Created with assistance from Claude (https://claude.ai) by Anthropic.
// MIT License — see LICENSE file for details.

import Carbon
import Cocoa
import ServiceManagement

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    let store = LayoutStore.shared
    /// Accessibility calls block on the target app, so they run off the main thread, one at a time.
    let axQueue = DispatchQueue(label: "MacWindowLayoutMenuBar.ax", qos: .userInitiated)

    var currentDisplays: [DisplayInfo] = []
    var currentKey: String { Displays.configKey(currentDisplays) }
    var lastAction = "Nothing yet"
    var displayChangeWork: DispatchWorkItem?
    var trustTimer: Timer?

    lazy var updateMenuItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")

    // UserDefaults keys
    let kRestoreOnDisplayChange = "restore_on_display_change"
    let kRestoreOnAppLaunch = "restore_on_app_launch"
    let kHotKeys = "hot_keys"

    var defaults: UserDefaults { .standard }

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        defaults.register(defaults: [kRestoreOnDisplayChange: true, kRestoreOnAppLaunch: true, kHotKeys: true])

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let img = NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: "MacWindowLayoutMenuBar") {
            img.isTemplate = true
            statusItem.button?.image = img
        } else {
            statusItem.button?.title = "🪟"
        }
        let menu = NSMenu()
        menu.delegate = self   // rebuilt every time it opens
        statusItem.menu = menu

        currentDisplays = Displays.current()

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appLaunched(_:)),
                                                          name: NSWorkspace.didLaunchApplicationNotification, object: nil)

        applyHotKeys()

        if !WindowManager.isTrusted {
            WindowManager.requestTrust()
            watchForTrust()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.runUpdateCheck(quiet: true) }
    }

    // MARK: - Menu

    func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()
        currentDisplays = Displays.current()
        let layout = store.layouts[currentKey]

        if !WindowManager.isTrusted {
            let warn = NSMenuItem(title: "⚠️  Allow Accessibility Access…", action: #selector(grantAccess), keyEquivalent: "")
            warn.target = self
            warn.toolTip = "Needed to read and move other apps' windows."
            menu.addItem(warn)
            menu.addItem(.separator())
        }

        // Current display configuration and its layout
        menu.addItem(info(Displays.describe(currentDisplays)))
        if let layout = layout {
            menu.addItem(info("\(layout.windows.count) windows stored · \(relative(layout.updated))", indent: 1, small: true))
        } else {
            menu.addItem(info("No windows stored for this display setup", indent: 1, small: true))
        }
        menu.addItem(.separator())

        let restore = item("Restore Windows", #selector(restoreAll), key: "r")
        restore.isEnabled = layout != nil
        menu.addItem(restore)
        menu.addItem(.separator())

        // Active app
        if let front = frontApp() {
            let name = front.localizedName ?? "?"
            let header = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            header.image = front.icon.map { icon in
                let i = icon.copy() as! NSImage
                i.size = NSSize(width: 16, height: 16)
                return i
            }
            header.isEnabled = false
            menu.addItem(header)
            menu.addItem(item("Store All Windows for \(name)", #selector(storeFrontApp), indent: 1))
            menu.addItem(item("Store Active Window", #selector(storeActiveWindow), indent: 1))
            if layout?.windows.contains(where: { $0.bundleID == front.bundleIdentifier }) == true {
                menu.addItem(item("Restore Windows for \(name)", #selector(restoreFrontApp), indent: 1))
            }
        }
        menu.addItem(item("Store Windows for All Applications", #selector(storeAll), key: "s"))
        menu.addItem(.separator())

        menu.addItem(storedLayoutsItem())
        menu.addItem(info("Last: \(lastAction)", small: true))
        menu.addItem(.separator())

        menu.addItem(preferencesItem())

        let help = NSMenu()
        help.addItem(item("About MacWindowLayoutMenuBar", #selector(showAbout)))
        updateMenuItem.target = self
        help.addItem(updateMenuItem)
        help.addItem(.separator())
        help.addItem(item("Show Layouts File in Finder", #selector(revealLayouts)))
        help.addItem(item("Accessibility Settings…", #selector(openAccessibility)))
        help.addItem(item("GitHub: baldwinsung", #selector(openGitHub)))
        let helpItem = NSMenuItem(title: "Help", action: nil, keyEquivalent: "")
        helpItem.submenu = help
        menu.addItem(helpItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    func storedLayoutsItem() -> NSMenuItem {
        let sub = NSMenu()
        let layouts = store.layouts.values.sorted { $0.updated > $1.updated }
        if layouts.isEmpty {
            sub.addItem(info("None yet: Store Windows first"))
        }
        for layout in layouts {
            let isCurrent = layout.key == currentKey
            let entry = NSMenuItem(title: "\(Displays.describe(layout.displays)) — \(layout.windows.count) windows",
                                   action: nil, keyEquivalent: "")
            entry.state = isCurrent ? .on : .off
            let detail = NSMenu()
            detail.addItem(info("Stored \(relative(layout.updated))\(isCurrent ? " · active now" : "")", small: true))
            detail.addItem(.separator())
            for (bundleID, windows) in Dictionary(grouping: layout.windows, by: \.bundleID)
                .sorted(by: { $0.value[0].appName.lowercased() < $1.value[0].appName.lowercased() }) {
                let appItem = NSMenuItem(title: "\(windows[0].appName) (\(windows.count))", action: nil, keyEquivalent: "")
                let appMenu = NSMenu()
                for w in windows {
                    let t = w.title.isEmpty ? "Untitled" : (w.title.count > 50 ? String(w.title.prefix(47)) + "…" : w.title)
                    appMenu.addItem(info("\(t)  \(Int(w.width))×\(Int(w.height)) at \(Int(w.x)),\(Int(w.y))", small: true))
                }
                appMenu.addItem(.separator())
                let forget = item("Forget \(windows[0].appName) Windows", #selector(forgetApp(_:)))
                forget.representedObject = [layout.key, bundleID]
                appMenu.addItem(forget)
                appItem.submenu = appMenu
                detail.addItem(appItem)
            }
            detail.addItem(.separator())
            let forget = item("Forget This Layout…", #selector(forgetLayout(_:)))
            forget.representedObject = layout.key
            detail.addItem(forget)
            entry.submenu = detail
            sub.addItem(entry)
        }
        let parent = NSMenuItem(title: "Stored Layouts", action: nil, keyEquivalent: "")
        parent.submenu = sub
        return parent
    }

    func preferencesItem() -> NSMenuItem {
        let prefs = NSMenu()
        func toggle(_ title: String, _ key: String, tip: String) {
            let i = item(title, #selector(togglePref(_:)))
            i.representedObject = key
            i.state = defaults.bool(forKey: key) ? .on : .off
            i.toolTip = tip
            prefs.addItem(i)
        }
        let login = item("Open at Login", #selector(toggleLaunchAtLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        prefs.addItem(login)
        prefs.addItem(.separator())
        toggle("Restore When Displays Change", kRestoreOnDisplayChange,
               tip: "Restore the stored layout when a display connects or disconnects, or changes resolution or arrangement.")
        toggle("Restore When Apps Launch", kRestoreOnAppLaunch,
               tip: "Put a newly launched app's windows where they are stored for this display setup.")
        prefs.addItem(.separator())
        toggle("Hot Keys: ⌃⌥⌘S Store All, ⌃⌥⌘R Restore", kHotKeys,
               tip: "Work anywhere, menu closed.")
        let parent = NSMenuItem(title: "Preferences", action: nil, keyEquivalent: "")
        parent.submenu = prefs
        return parent
    }

    // MARK: - Actions

    @objc func storeAll() {
        guard ensureTrusted() else { return }
        let displays = Displays.current()
        axQueue.async {
            let windows = WindowManager.capture(WindowManager.runningApps())
            DispatchQueue.main.async {
                self.store.store(windows, displays: displays, replacing: { _ in true })
                let apps = Set(windows.map(\.bundleID)).count
                self.lastAction = "Stored \(windows.count) windows of \(apps) apps"
                self.flash("✓")
            }
        }
    }

    @objc func storeFrontApp() {
        guard ensureTrusted(), let app = frontApp(), let bid = app.bundleIdentifier else { return }
        let displays = Displays.current()
        axQueue.async {
            let windows = WindowManager.capture([app])
            DispatchQueue.main.async {
                self.store.store(windows, displays: displays, replacing: { $0.bundleID == bid })
                self.lastAction = "Stored \(windows.count) windows of \(app.localizedName ?? bid)"
                self.flash("✓")
            }
        }
    }

    @objc func storeActiveWindow() {
        guard ensureTrusted(), let app = frontApp(), let bid = app.bundleIdentifier else { return }
        let displays = Displays.current()
        axQueue.async {
            guard let w = WindowManager.focusedWindow(of: app) else {
                DispatchQueue.main.async { self.lastAction = "\(app.localizedName ?? bid) has no active window to store" }
                return
            }
            let snap = WindowManager.snapshot(w)
            DispatchQueue.main.async {
                // Replace the stored window this one would have matched.
                self.store.store([snap], displays: displays, replacing: {
                    $0.bundleID == bid && (snap.title.isEmpty ? $0.index == snap.index : $0.title == snap.title)
                })
                self.lastAction = "Stored \(app.localizedName ?? bid) window “\(snap.title)”"
                self.flash("✓")
            }
        }
    }

    @objc func restoreAll() { restore(onlyBundleID: nil, reason: nil) }

    @objc func restoreFrontApp() {
        guard let bid = frontApp()?.bundleIdentifier else { return }
        restore(onlyBundleID: bid, reason: nil)
    }

    func restore(onlyBundleID: String?, reason: String?, quietIfNothing: Bool = false) {
        guard WindowManager.isTrusted || !quietIfNothing else { return }
        guard ensureTrusted() else { return }
        currentDisplays = Displays.current()
        guard let layout = store.layouts[currentKey] else {
            if !quietIfNothing { lastAction = "No stored layout for \(Displays.describe(currentDisplays))" }
            return
        }
        axQueue.async {
            let result = WindowManager.restore(layout, onlyBundleID: onlyBundleID)
            DispatchQueue.main.async {
                if quietIfNothing && result.moved == 0 { return }
                self.lastAction = "Restored\(reason.map { " (\($0))" } ?? ""): \(result.summary)"
                if result.moved > 0 { self.flash("✓") }
            }
        }
    }

    @objc func forgetApp(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        store.removeApp(bundleID: pair[1], key: pair[0])
        lastAction = "Forgot stored windows"
    }

    @objc func forgetLayout(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let layout = store.layouts[key] else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Forget the layout for \(Displays.describe(layout.displays))?"
        alert.informativeText = "Its \(layout.windows.count) stored windows are removed. This cannot be undone."
        alert.addButton(withTitle: "Forget")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            store.remove(key: key)
            lastAction = "Forgot a layout"
        }
    }

    // MARK: - Automatic triggers

    /// Fires for many reasons (Dock, menu bar, wake); only a different display
    /// configuration triggers a restore. Waits for macOS to finish shuffling
    /// windows onto the remaining displays first.
    @objc func screensChanged() {
        displayChangeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let before = self.currentKey
            self.currentDisplays = Displays.current()
            guard self.currentKey != before else { return }
            self.lastAction = "Displays changed to \(Displays.describe(self.currentDisplays))"
            if self.defaults.bool(forKey: self.kRestoreOnDisplayChange) {
                self.restore(onlyBundleID: nil, reason: "displays changed", quietIfNothing: true)
            }
        }
        displayChangeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    /// Windows appear a moment after launch, so try a few times.
    @objc func appLaunched(_ note: Notification) {
        guard defaults.bool(forKey: kRestoreOnAppLaunch), WindowManager.isTrusted,
              let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bid = app.bundleIdentifier,
              store.layouts[currentKey]?.windows.contains(where: { $0.bundleID == bid }) == true else { return }
        for delay in [1.0, 2.5, 5.0, 8.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                self.restore(onlyBundleID: bid, reason: "\(app.localizedName ?? bid) launched", quietIfNothing: true)
            }
        }
    }

    func applyHotKeys() {
        HotKeys.shared.unregisterAll()
        guard defaults.bool(forKey: kHotKeys) else { return }
        HotKeys.shared.register(keyCode: kVK_ANSI_S, id: 1) { [weak self] in self?.storeAll() }
        HotKeys.shared.register(keyCode: kVK_ANSI_R, id: 2) { [weak self] in self?.restoreAll() }
    }

    @objc func togglePref(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        defaults.set(!defaults.bool(forKey: key), forKey: key)
        if key == kHotKeys { applyHotKeys() }
    }

    // MARK: - Accessibility

    func ensureTrusted() -> Bool {
        if WindowManager.isTrusted { return true }
        grantAccess()
        return false
    }

    @objc func grantAccess() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "MacWindowLayoutMenuBar needs Accessibility access"
        alert.informativeText = """
            It reads and moves other apps' windows through the Accessibility API.

            Open System Settings → Privacy & Security → Accessibility and turn on MacWindowLayoutMenuBar. \
            If it is already listed and on (after an update), select it, remove it with −, and add it again: \
            each build is signed differently, and macOS ties the permission to the signature.
            """
        alert.addButton(withTitle: "Open Accessibility Settings")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            WindowManager.requestTrust()
            WindowManager.openAccessibilitySettings()
            watchForTrust()
        }
    }

    @objc func openAccessibility() { WindowManager.openAccessibilitySettings() }

    func watchForTrust() {
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            guard WindowManager.isTrusted else { return }
            t.invalidate()
            self?.lastAction = "Accessibility access granted"
            self?.flash("✓")
        }
    }

    // MARK: - Launch at Login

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

    // MARK: - About / Help

    static let repoURL = "https://github.com/baldwinsung/windowlayout-menubar"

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
        add("Keeps windows in their place: stores where your windows are for each combination of displays, and puts them back when that combination returns.\n\n", font: body)
        add("Permissions\n", font: bold)
        add("Accessibility, to read and move other apps' windows. Nothing else.\n\n", font: body)
        add("Privacy\n", font: bold)
        add("No analytics or telemetry. Layouts (app names, window titles, positions) stay in ~/Library/Application Support/MacWindowLayoutMenuBar. The only network use is the update check against GitHub.\n\n", font: body)
        add("Source code (MIT License)", font: body, link: AppDelegate.repoURL)
        add("\nRequires macOS 13 or later.", font: body)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    @objc func revealLayouts() {
        if !FileManager.default.fileExists(atPath: store.fileURL.path) { store.save() }
        NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
    }

    @objc func openGitHub() {
        if let url = URL(string: "https://github.com/baldwinsung") { NSWorkspace.shared.open(url) }
    }

    // MARK: - Updates

    var pendingRelease: Updater.Release?

    @objc func checkForUpdates() {
        if let rel = pendingRelease { offerUpdate(rel) } else { runUpdateCheck(quiet: false) }
    }

    func runUpdateCheck(quiet: Bool) {
        if !quiet { updateMenuItem.title = "Checking for Updates…" }
        Updater.latest { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch result {
                case .success(let rel) where rel.build > Updater.currentBuild:
                    self.pendingRelease = rel
                    self.updateMenuItem.title = "⬆︎ Update to \(rel.displayVersion)…"
                    if !quiet { self.offerUpdate(rel) }
                case .success:
                    self.updateMenuItem.title = "Check for Updates…"
                    if !quiet { self.showAlert("You're up to date", message: "MacWindowLayoutMenuBar \(Updater.currentDisplayVersion) is the latest version.") }
                case .failure(let err):
                    self.updateMenuItem.title = "Check for Updates…"
                    if !quiet { self.showAlert("Update check failed", message: err.localizedDescription) }
                }
            }
        }
    }

    func offerUpdate(_ rel: Updater.Release) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "MacWindowLayoutMenuBar \(rel.displayVersion) is available"
        alert.informativeText = "You have \(Updater.currentDisplayVersion).\n\n\(rel.notes)\n\nInstalling quits the app, replaces it in /Applications and reopens it. Stored layouts are kept. macOS will ask for Accessibility access again."
        alert.addButton(withTitle: "Install & Relaunch")
        alert.addButton(withTitle: "Release Notes")
        alert.addButton(withTitle: "Later")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            updateMenuItem.title = "Downloading \(rel.displayVersion)…"
            Updater.install(rel) { [weak self] err in
                guard let err = err else { return }
                DispatchQueue.main.async {
                    self?.updateMenuItem.title = "⬆︎ Update to \(rel.displayVersion)…"
                    self?.showAlert("Update failed", message: err.localizedDescription)
                }
            }
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(rel.pageURL)
        default:
            break
        }
    }

    // MARK: - Helpers

    /// The app the user was in. The menu doesn't activate this (accessory) app,
    /// so the frontmost app is still theirs while the menu is open.
    func frontApp() -> NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              app.activationPolicy == .regular else { return nil }
        return app
    }

    func item(_ title: String, _ action: Selector, key: String = "", indent: Int = 0) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty { i.keyEquivalentModifierMask = [.control, .option, .command] }
        i.target = self
        i.indentationLevel = indent
        return i
    }

    func info(_ text: String, indent: Int = 0, small: Bool = false) -> NSMenuItem {
        let i = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        if small {
            i.attributedTitle = NSAttributedString(string: text, attributes: [
                .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor])
        }
        i.isEnabled = false
        i.indentationLevel = indent
        return i
    }

    func relative(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f.localizedString(for: date, relativeTo: Date())
    }

    /// Briefly shows a mark next to the icon so a hot key press has visible feedback.
    func flash(_ mark: String) {
        statusItem.button?.title = " " + mark
        statusItem.button?.imagePosition = .imageLeading
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.statusItem.button?.title = ""
        }
    }

    func showAlert(_ title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === statusItem.menu { rebuild(menu) }
    }
}
