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

    var summary: String {
        var parts = ["\(moved) moved"]
        if alreadyPlaced > 0 { parts.append("\(alreadyPlaced) in place") }
        if notFound > 0 { parts.append("\(notFound) not found") }
        if refused > 0 { parts.append("\(refused) refused") }
        if launched > 0 { parts.append("\(launched) apps opened") }
        return parts.joined(separator: ", ")
    }
}

extension WindowManager {

    // MARK: Opening saved apps

    /// Opens saved apps that aren't running, in the background. Returns how many.
    static func launchMissingApps(_ layout: Layout) -> Int {
        let running = Set(runningApps().compactMap(\.bundleIdentifier))
        var launched = 0
        for bundleID in Set(layout.windows.map(\.bundleID)) where !running.contains(bundleID) {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { continue }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: config)
            launched += 1
        }
        return launched
    }

    // MARK: Windows on every Space

    private typealias CreateWithRemoteTokenFn = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    private static let createWithRemoteToken: CreateWithRemoteTokenFn? = {
        guard let h = dlopen(nil, RTLD_NOW), let p = dlsym(h, "_AXUIElementCreateWithRemoteToken") else { return nil }
        return unsafeBitCast(p, to: CreateWithRemoteTokenFn.self)
    }()

    /// Accessibility elements for an app's standard windows on *every* Space.
    /// kAXWindowsAttribute only lists the current Space, so this also probes
    /// the app's element IDs directly (the technique AltTab uses), then drops
    /// minimized windows and duplicates.
    static func allSpacesWindows(of app: NSRunningApplication) -> [LiveWindow] {
        var elements: [AXUIElement] = []
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 1.0)
        elements += attribute(axApp, kAXWindowsAttribute) as? [AXUIElement] ?? []

        if let create = createWithRemoteToken {
            var token = Data(count: 20)
            var pid = app.processIdentifier
            var zero: Int32 = 0
            var magic: Int32 = 0x636f_636f   // 'coco'
            token.replaceSubrange(0..<4, with: Data(bytes: &pid, count: 4))
            token.replaceSubrange(4..<8, with: Data(bytes: &zero, count: 4))
            token.replaceSubrange(8..<12, with: Data(bytes: &magic, count: 4))
            for elementID: UInt64 in 0..<1000 {
                var id = elementID
                token.replaceSubrange(12..<20, with: Data(bytes: &id, count: 8))
                if let el = create(token as CFData)?.takeRetainedValue(),
                   (attribute(el, kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole {
                    elements.append(el)
                }
            }
        }

        var seen = Set<CGWindowID>()
        var out: [LiveWindow] = []
        for w in elements {
            guard (attribute(w, kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole,
                  (attribute(w, kAXMinimizedAttribute) as? Bool) != true,
                  let f = frame(of: w) else { continue }
            if let id = Spaces.windowID(of: w) {
                guard seen.insert(id).inserted else { continue }
            }
            out.append(LiveWindow(element: w, app: app, title: (attribute(w, kAXTitleAttribute) as? String) ?? "",
                                  index: out.count, frame: f))
        }
        return out
    }

    // MARK: Restoring

    /// Puts open windows back where `layout` has them. Each saved window is
    /// matched to an open window of the same app: by exact title first, then
    /// by closest size (window order changes with focus; size rarely does).
    /// Windows keep the Desktop they're on: macOS doesn't let other apps move
    /// windows between Spaces.
    static func restore(_ layout: Layout) -> RestoreResult {
        var result = RestoreResult()
        let running = runningApps()
        for (bundleID, saved) in Dictionary(grouping: layout.windows, by: \.bundleID) {
            guard let app = running.first(where: { $0.bundleIdentifier == bundleID }) else {
                result.notFound += saved.count
                continue
            }
            var live = allSpacesWindows(of: app)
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
            result.notFound += unmatched.count

            for (s, w) in pairs {
                if isClose(w.frame, s.frame) {
                    result.alreadyPlaced += 1
                } else if setFrame(w.element, s.frame) {
                    result.moved += 1
                } else {
                    result.refused += 1
                }
            }
        }
        return result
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
