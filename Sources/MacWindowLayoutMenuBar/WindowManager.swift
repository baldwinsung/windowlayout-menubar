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

/// Reads other apps' windows. The Accessibility API (System Settings →
/// Privacy & Security → Accessibility) only sees the current Space, so
/// saving uses macOS's window list, which covers every Space, and the
/// Accessibility API only to fill in titles and drop minimized windows and
/// dialogs it can see.
enum WindowManager {

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows macOS's own "would like to control this computer" prompt if the
    /// app is not trusted yet.
    @discardableResult
    static func requestTrust() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Screen Recording permission: macOS hides window titles of other Spaces
    /// without it. CGPreflightScreenCaptureAccess can stay false after the
    /// grant, so also check what actually matters: whether the window list
    /// carries another app's window title.
    static var canReadAllTitles: Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        let me = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { w in
            (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != me &&
            (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 &&
            !((w[kCGWindowName as String] as? String) ?? "").isEmpty
        }
    }

    /// Shows macOS's Screen Recording prompt. Called once ever (see AppDelegate):
    /// asking on every launch turned into a Quit & Reopen loop.
    static func requestTitleAccess() {
        _ = CGRequestScreenCaptureAccess()
    }

    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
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
    /// Window titles off the current Space need Screen Recording permission;
    /// without it those windows are saved with an empty title.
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
