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

/// Reads other apps' windows through the Accessibility API
/// (System Settings → Privacy & Security → Accessibility). Sees the current
/// Space only; skips full-screen and minimized windows.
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
