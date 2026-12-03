// MacWindowLayoutMenuBar
// Created with assistance from Claude (https://claude.ai) by Anthropic.
// MIT License — see LICENSE file for details.

import Cocoa
import ApplicationServices

struct RestoreResult {
    var moved = 0
    var alreadyPlaced = 0
    var notFound = 0     // saved windows with no open window to match (yet)
    var refused = 0      // the app ignored the move/resize
    var launched = 0     // saved apps that weren't running and were opened
    var opened = 0       // new windows opened for apps with fewer windows than saved

    var summary: String {
        var parts = ["\(moved) moved"]
        if alreadyPlaced > 0 { parts.append("\(alreadyPlaced) in place") }
        if notFound > 0 { parts.append("\(notFound) not found") }
        if refused > 0 { parts.append("\(refused) refused") }
        if launched > 0 { parts.append("\(launched) apps opened") }
        if opened > 0 { parts.append("\(opened) windows opened") }
        return parts.joined(separator: ", ")
    }
}

/// The state of one restore, kept across its passes. Touched only on the AX queue.
final class RestoreRun {
    let savedByApp: [String: [StoredWindow]]
    /// Passes in a row an app's windows must be found in place before it is
    /// left alone: 1 for a manual restore; more at login, where apps may still
    /// move their own windows right after opening.
    let settlePasses: Int
    var launchable = Set<String>()   // saved apps that are installed
    var launched = 0
    var opened = 0
    var openedFor = Set<String>()    // apps already given new windows
    var matched: [String: [(StoredWindow, AXUIElement)]] = [:]
    var refusedFor: [String: Int] = [:]   // matched windows the app wouldn't let us move
    var movedWindows = Set<String>()      // "bundleID#index" of saved windows moved during this run
    var streak: [String: Int] = [:]
    var settled = Set<String>()
    var results: [String: RestoreResult] = [:]

    init(_ layout: Layout, settlePasses: Int) {
        savedByApp = Dictionary(grouping: layout.windows, by: \.bundleID)
        self.settlePasses = settlePasses
    }

    var finished: Bool { settled.count == savedByApp.count }

    func noteSettled(_ bundleID: String, inPlace: Bool) {
        streak[bundleID] = inPlace ? streak[bundleID, default: 0] + 1 : 0
        if streak[bundleID, default: 0] >= settlePasses { settled.insert(bundleID) }
    }

    var total: RestoreResult {
        var t = RestoreResult()
        for r in results.values {
            t.alreadyPlaced += r.alreadyPlaced; t.notFound += r.notFound; t.refused += r.refused
        }
        t.moved = movedWindows.count
        t.launched = launched
        t.opened = opened
        return t
    }
}

private extension StoredWindow {
    var key: String { "\(bundleID)#\(index)" }
}

extension WindowManager {

    // MARK: Opening saved apps

    /// Opens saved apps that aren't running, in the background. Records which
    /// saved apps are installed (worth waiting for) and how many it opened.
    static func launchMissingApps(_ run: RestoreRun) {
        let running = Set(runningApps().compactMap(\.bundleIdentifier))
        for bundleID in run.savedByApp.keys {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { continue }
            run.launchable.insert(bundleID)
            guard !running.contains(bundleID) else { continue }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: config)
            run.launched += 1
        }
    }

    // MARK: Windows on every Space

    private typealias CreateWithRemoteTokenFn = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    private static let createWithRemoteToken: CreateWithRemoteTokenFn? = {
        guard let h = dlopen(nil, RTLD_NOW), let p = dlsym(h, "_AXUIElementCreateWithRemoteToken") else { return nil }
        return unsafeBitCast(p, to: CreateWithRemoteTokenFn.self)
    }()

    /// Accessibility elements for an app's standard windows, current Space
    /// first. kAXWindowsAttribute only lists the current Space, so when that
    /// gives fewer than `need` windows this also probes the app's element IDs
    /// directly (the technique AltTab uses). The probe is the slow part, so it
    /// runs only when windows are missing, stops as soon as it has `need`, uses
    /// a short timeout per element, and gives up on an app that stops answering
    /// (still launching or busy; the next pass tries again).
    static func allSpacesWindows(of app: NSRunningApplication, need: Int) -> [LiveWindow] {
        var seen = Set<CGWindowID>()
        var out: [LiveWindow] = []
        func add(_ w: AXUIElement) {
            guard (attribute(w, kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole,
                  (attribute(w, kAXMinimizedAttribute) as? Bool) != true,
                  let f = frame(of: w) else { return }
            if let id = Spaces.windowID(of: w) {
                guard seen.insert(id).inserted else { return }
            }
            out.append(LiveWindow(element: w, app: app, title: (attribute(w, kAXTitleAttribute) as? String) ?? "",
                                  index: out.count, frame: f))
        }

        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.5)
        (attribute(axApp, kAXWindowsAttribute) as? [AXUIElement] ?? []).forEach(add)
        guard out.count < need, let create = createWithRemoteToken else { return out }

        var token = Data(count: 20)
        var pid = app.processIdentifier
        var zero: Int32 = 0
        var magic: Int32 = 0x636f_636f   // 'coco'
        token.replaceSubrange(0..<4, with: Data(bytes: &pid, count: 4))
        token.replaceSubrange(4..<8, with: Data(bytes: &zero, count: 4))
        token.replaceSubrange(8..<12, with: Data(bytes: &magic, count: 4))
        for elementID: UInt64 in 0..<1000 {
            if out.count >= need { break }
            var id = elementID
            token.replaceSubrange(12..<20, with: Data(bytes: &id, count: 8))
            guard let el = create(token as CFData)?.takeRetainedValue() else { continue }
            AXUIElementSetMessagingTimeout(el, 0.1)
            var subrole: AnyObject?
            let err = AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &subrole)
            if err == .cannotComplete { break }   // app not answering: try again next pass
            if err == .success, (subrole as? String) == kAXStandardWindowSubrole { add(el) }
        }
        return out
    }

    // MARK: Restoring

    /// One pass of a restore run: puts open windows back where the layout has
    /// them. Each saved window is matched to an open window of the same app:
    /// by exact title first, then by closest size (window order changes with
    /// focus; size rarely does). Windows keep the Desktop they're on: macOS
    /// doesn't let other apps move windows between Spaces.
    ///
    /// Apps are skipped once settled: every saved window matched and found
    /// already in place `run.settlePasses` passes in a row. Matched windows are
    /// remembered, so re-checking them is cheap (no window search). Apps still
    /// launching are left for a later pass instead of being waited on.
    ///
    /// With `canOpen`, an app with fewer windows than saved (two Terminal
    /// windows saved, one reopened) gets the rest via its own "New … Window"
    /// menu item, once per run; a later pass places them.
    static func restorePass(_ run: RestoreRun, canOpen: Bool) {
        let running = runningApps()
        for (bundleID, saved) in run.savedByApp where !run.settled.contains(bundleID) {
            var r = RestoreResult()
            defer { run.results[bundleID] = r }
            guard let app = running.first(where: { $0.bundleIdentifier == bundleID }) else {
                r.notFound = saved.count
                if !run.launchable.contains(bundleID) { run.settled.insert(bundleID) }   // not installed: nothing to wait for
                continue
            }
            guard app.isFinishedLaunching else { r.notFound = saved.count; continue }

            // Cheap re-check of windows matched on an earlier pass.
            if let pairs = run.matched[bundleID] {
                var lost = false
                for (s, w) in pairs {
                    guard let f = frame(of: w) else { lost = true; break }   // window closed: match again
                    if isClose(f, s.frame) { if !run.movedWindows.contains(s.key) { r.alreadyPlaced += 1 } }
                    else if setFrame(w, s.frame) { r.moved += 1; run.movedWindows.insert(s.key) }
                    else { r.refused += 1 }
                }
                if !lost {
                    r.refused += run.refusedFor[bundleID, default: 0]
                    run.noteSettled(bundleID, inPlace: r.moved == 0)
                    continue
                }
                run.matched[bundleID] = nil
                r = RestoreResult()
            }

            var live = allSpacesWindows(of: app, need: saved.count)
            if canOpen, !live.isEmpty, live.count < saved.count, !run.openedFor.contains(bundleID) {
                run.openedFor.insert(bundleID)
                run.opened += openNewWindows(app, count: saved.count - live.count)
                r.notFound = saved.count
                continue   // placed on a later pass, once they exist
            }
            var pairs: [(StoredWindow, LiveWindow)] = []
            var unmatched: [StoredWindow] = []
            for s in saved.sorted(by: { $0.index < $1.index }) {
                if !s.title.isEmpty, let i = live.firstIndex(where: { $0.title == s.title }) {
                    pairs.append((s, live.remove(at: i)))
                } else {
                    unmatched.append(s)
                }
            }
            while !unmatched.isEmpty && !live.isEmpty {
                var best = (s: 0, l: 0, cost: Double.infinity)
                for (si, s) in unmatched.enumerated() {
                    for (li, l) in live.enumerated() {
                        let cost = abs(l.frame.width - s.width) + abs(l.frame.height - s.height) + Double(abs(l.index - s.index))
                        if cost < best.cost { best = (si, li, cost) }
                    }
                }
                pairs.append((unmatched.remove(at: best.s), live.remove(at: best.l)))
            }
            r.notFound = unmatched.count

            var kept: [(StoredWindow, AXUIElement)] = []
            for (s, w) in pairs {
                if isClose(w.frame, s.frame) {
                    if !run.movedWindows.contains(s.key) { r.alreadyPlaced += 1 }
                    kept.append((s, w.element))
                } else if setFrame(w.element, s.frame) {
                    r.moved += 1
                    run.movedWindows.insert(s.key)
                    kept.append((s, w.element))
                } else {
                    r.refused += 1   // the app won't take it; not retried
                }
            }
            if unmatched.isEmpty {
                run.matched[bundleID] = kept
                run.refusedFor[bundleID] = r.refused
                run.noteSettled(bundleID, inPlace: r.moved == 0)
            }
        }
    }

    /// Opens `count` new windows in `app` by pressing its ⌘N menu item, but
    /// only when that item is a *window* (Terminal "New Window with Profile",
    /// Finder "New Finder Window", Safari "New Window"), never a document
    /// (TextEdit "New"), so no stray untitled documents. Returns how many.
    static func openNewWindows(_ app: NSRunningApplication, count: Int) -> Int {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 2.0)
        guard let bar = attribute(axApp, kAXMenuBarAttribute) else { return 0 }
        guard let item = newWindowItem(in: bar as! AXUIElement, depth: 0) else { return 0 }
        var opened = 0
        for _ in 0..<count where AXUIElementPerformAction(item, kAXPressAction as CFString) == .success {
            opened += 1
            usleep(100_000)
        }
        return opened
    }

    private static func newWindowItem(in element: AXUIElement, depth: Int) -> AXUIElement? {
        guard depth < 5, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        for c in children {
            let title = (attribute(c, kAXTitleAttribute) as? String) ?? ""
            let key = (attribute(c, kAXMenuItemCmdCharAttribute) as? String) ?? ""
            let mods = (attribute(c, kAXMenuItemCmdModifiersAttribute) as? Int) ?? -1
            if key.uppercased() == "N", mods == 0, title.localizedCaseInsensitiveContains("window"),
               (attribute(c, kAXEnabledAttribute) as? Bool) != false {
                return c
            }
            if let found = newWindowItem(in: c, depth: depth + 1) { return found }
        }
        return nil
    }

    /// Size, then position, then size again: a window moving onto a smaller
    /// display may be clamped until it is there.
    static func setFrame(_ w: AXUIElement, _ r: CGRect) -> Bool {
        var size = r.size
        var origin = r.origin
        guard let sv = AXValueCreate(.cgSize, &size), let pv = AXValueCreate(.cgPoint, &origin) else { return false }
        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, sv)
        let moved = AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, pv)
        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, sv)
        return moved == .success
    }

    static func isClose(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }

    // MARK: Login

    /// True when this launch is part of logging in: the user's console
    /// session started under 3 minutes ago. A manual launch or an update
    /// relaunch later in the day doesn't restore on its own.
    static func launchedAtLogin() -> Bool {
        let user = NSUserName()
        var loginTime: TimeInterval?
        setutxent()
        while let entry = getutxent() {
            var e = entry.pointee
            guard Int32(e.ut_type) == USER_PROCESS else { continue }
            let name = withUnsafeBytes(of: &e.ut_user) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            let line = withUnsafeBytes(of: &e.ut_line) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            if name == user && line == "console" {
                loginTime = TimeInterval(e.ut_tv.tv_sec)
            }
        }
        endutxent()
        guard let t = loginTime else { return false }
        return Date().timeIntervalSince1970 - t < 180
    }
}
