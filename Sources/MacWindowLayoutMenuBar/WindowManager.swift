// MacWindowLayoutMenuBar
// Created with assistance from Claude (https://claude.ai) by Anthropic.
// MIT License — see LICENSE file for details.

import Cocoa
import ApplicationServices

/// A window of a running app, as the Accessibility API sees it.
struct LiveWindow {
    let element: AXUIElement
    let app: NSRunningApplication
    let title: String
    let index: Int
    let frame: CGRect
}

struct RestoreResult {
    var moved = 0
    var alreadyPlaced = 0
    var missing = 0     // stored windows with no open window to match
    var failed = 0      // the app refused the move/resize

    var total: Int { moved + alreadyPlaced + missing + failed }

    var summary: String {
        var parts = ["\(moved) moved"]
        if alreadyPlaced > 0 { parts.append("\(alreadyPlaced) already in place") }
        if missing > 0 { parts.append("\(missing) not open") }
        if failed > 0 { parts.append("\(failed) refused") }
        return parts.joined(separator: ", ")
    }

    static func + (a: RestoreResult, b: RestoreResult) -> RestoreResult {
        RestoreResult(moved: a.moved + b.moved, alreadyPlaced: a.alreadyPlaced + b.alreadyPlaced,
                      missing: a.missing + b.missing, failed: a.failed + b.failed)
    }
}

/// Reads and moves windows of other apps through the Accessibility API
/// (System Settings → Privacy & Security → Accessibility). It
/// cannot move windows between Spaces and skips full-screen and minimized
/// windows.
enum WindowManager {

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows macOS's own "would like to control this computer" prompt if the
    /// app is not trusted yet.
    @discardableResult
    static func requestTrust() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Regular (Dock) apps other than this one.
    static func runningApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != nil &&
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
    }

    // MARK: Reading

    static func windows(of app: NSRunningApplication) -> [LiveWindow] {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 1.0)   // a hung app must not hang us
        guard let list = attribute(axApp, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        var out: [LiveWindow] = []
        for w in list {
            guard (attribute(w, kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole,
                  (attribute(w, kAXMinimizedAttribute) as? Bool) != true,
                  (attribute(w, "AXFullScreen") as? Bool) != true,
                  let f = frame(of: w) else { continue }
            out.append(LiveWindow(element: w, app: app, title: (attribute(w, kAXTitleAttribute) as? String) ?? "",
                                  index: out.count, frame: f))
        }
        return out
    }

    static func focusedWindow(of app: NSRunningApplication) -> LiveWindow? {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 1.0)
        guard let raw = attribute(axApp, kAXFocusedWindowAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let focused = raw as! AXUIElement
        return windows(of: app).first { CFEqual($0.element, focused) }
    }

    static func snapshot(_ w: LiveWindow) -> StoredWindow {
        StoredWindow(bundleID: w.app.bundleIdentifier ?? "", appName: w.app.localizedName ?? "?",
                     title: w.title, index: w.index,
                     x: w.frame.origin.x, y: w.frame.origin.y, width: w.frame.width, height: w.frame.height)
    }

    static func capture(_ apps: [NSRunningApplication]) -> [StoredWindow] {
        apps.flatMap { windows(of: $0).map(snapshot) }
    }

    // MARK: Restoring

    /// Puts open windows back where `layout` has them. Each stored window is
    /// matched to an open window of the same app: by exact title first, then
    /// the remaining ones by closest size (window order changes with focus,
    /// size rarely does).
    static func restore(_ layout: Layout, onlyBundleID: String? = nil) -> RestoreResult {
        var result = RestoreResult()
        let stored = layout.windows.filter { onlyBundleID == nil || $0.bundleID == onlyBundleID }
        let running = runningApps()
        for (bundleID, appWindows) in Dictionary(grouping: stored, by: \.bundleID) {
            guard let app = running.first(where: { $0.bundleIdentifier == bundleID }) else {
                result.missing += appWindows.count
                continue
            }
            var live = windows(of: app)
            var pairs: [(StoredWindow, LiveWindow)] = []
            var unmatched: [StoredWindow] = []
            for s in appWindows.sorted(by: { $0.index < $1.index }) {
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
            result.missing += unmatched.count

            for (s, w) in pairs {
                if isClose(w.frame, s.frame) {
                    result.alreadyPlaced += 1
                } else if setFrame(w.element, s.frame) {
                    result.moved += 1
                } else {
                    result.failed += 1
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

    // MARK: Helpers

    static func isClose(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }

    static func attribute(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success ? value : nil
    }

    static func frame(of w: AXUIElement) -> CGRect? {
        guard let p = attribute(w, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = attribute(w, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin),
              AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
}
