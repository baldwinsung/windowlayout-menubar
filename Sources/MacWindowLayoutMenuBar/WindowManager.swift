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

/// Reads other apps' windows. Saving uses macOS's window list, which covers
/// every Space, and the Accessibility API (System Settings → Privacy &
/// Security → Accessibility) for window titles and to drop minimized windows
/// and dialogs. Titles come from Accessibility, not the window list, so the
/// app needs no Screen Recording permission.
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

    static func snapshot(_ w: LiveWindow) -> StoredWindow {
        StoredWindow(bundleID: w.app.bundleIdentifier ?? "", appName: w.app.localizedName ?? "?",
                     title: w.title, index: w.index,
                     x: w.frame.origin.x, y: w.frame.origin.y, width: w.frame.width, height: w.frame.height)
    }

    static func capture(_ apps: [NSRunningApplication]) -> [StoredWindow] {
        apps.flatMap { windows(of: $0).map(snapshot) }
    }

    // MARK: All Spaces

    /// Every standard window of every regular app, on every Space.
    /// The window list leaves out titles unless the app has Screen Recording
    /// permission, so titles come from Accessibility: kAXWindowsAttribute for
    /// the current Space, and the element probe Restore uses for the others.
    static func captureAllSpaces() -> [StoredWindow] {
        guard Spaces.isAvailable else { return capture(runningApps()) }   // fallback: current Space only

        let apps = runningApps()
        let byPID = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })

        // What Accessibility can tell us about windows on the current Space, by window ID.
        struct AXInfo { let title: String; let keep: Bool }
        var axInfo: [CGWindowID: AXInfo] = [:]
        for app in apps {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(axApp, 1.0)
            for w in attribute(axApp, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
                guard let id = Spaces.windowID(of: w) else { continue }
                let standard = (attribute(w, kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole
                let minimized = (attribute(w, kAXMinimizedAttribute) as? Bool) == true
                axInfo[id] = AXInfo(title: (attribute(w, kAXTitleAttribute) as? String) ?? "", keep: standard && !minimized)
            }
        }

        let spaces = Spaces.all()
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }

        // Windows on other Spaces: Accessibility can still reach them through
        // the element probe. Only for apps with a window that has no title yet.
        var candidates: [pid_t: (count: Int, untitled: Bool)] = [:]
        for w in list {
            guard (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, byPID[pid] != nil,
                  let id = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: bounds), r.width >= 50, r.height >= 50,
                  !Spaces.spaceIDs(for: id).isEmpty else { continue }
            let untitled = axInfo[id] == nil && ((w[kCGWindowName as String] as? String) ?? "").isEmpty
            let c = candidates[pid, default: (0, false)]
            candidates[pid] = (c.count + 1, c.untitled || untitled)
        }
        for (pid, c) in candidates where c.untitled {
            guard let app = byPID[pid] else { continue }
            for lw in allSpacesWindows(of: app, need: c.count) {
                guard let id = Spaces.windowID(of: lw.element), axInfo[id] == nil else { continue }
                axInfo[id] = AXInfo(title: lw.title, keep: true)
            }
        }
        var out: [StoredWindow] = []
        var perApp: [pid_t: Int] = [:]
        for w in list {
            guard (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,          // normal windows, not menus/overlays
                  let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let app = byPID[pid],
                  let id = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: bounds),
                  r.width >= 50, r.height >= 50,
                  ((w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0 else { continue }
            if let ax = axInfo[id], !ax.keep { continue }                            // dialog, panel or minimized
            // Not on any Space = hidden helper window or background tab: skip.
            guard let spaceID = Spaces.spaceIDs(for: id).first, let space = spaces[spaceID] else { continue }

            let cgTitle = w[kCGWindowName as String] as? String
            let title = (cgTitle?.isEmpty == false ? cgTitle : nil) ?? axInfo[id]?.title ?? ""
            let index = perApp[pid, default: 0]
            perApp[pid] = index + 1
            out.append(StoredWindow(bundleID: app.bundleIdentifier ?? "", appName: app.localizedName ?? "?",
                                    title: title, index: index,
                                    x: r.origin.x, y: r.origin.y, width: r.width, height: r.height,
                                    space: space.number, spaceID: space.id, fullScreen: space.fullScreen,
                                    windowID: id))
        }
        return out
    }

    // MARK: Helpers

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
