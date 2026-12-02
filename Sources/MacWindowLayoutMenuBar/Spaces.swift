// MacWindowLayoutMenuBar
// Created with assistance from Claude (https://claude.ai) by Anthropic.
// MIT License — see LICENSE file for details.

import Cocoa
import ApplicationServices

/// Which Space ("Desktop N") a window is on. macOS has no public API for
/// Spaces, so this uses the private CoreGraphics/SkyLight calls that window
/// tools (AltTab, yabai, Hammerspoon) rely on. They are looked up at run
/// time: if a macOS release removes them, `isAvailable` is false and the app
/// falls back to saving the current Space only, instead of crashing.
enum Spaces {
    struct Space {
        let id: Int
        /// 1-based position among its display's Spaces, as Mission Control shows them.
        let number: Int
        let fullScreen: Bool
    }

    private typealias MainConnectionFn = @convention(c) () -> Int32
    private typealias CopySpacesForWindowsFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias CopyManagedDisplaySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias AXGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let process = dlopen(nil, RTLD_NOW)
    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    private static func symbol<T>(_ names: [String], _: T.Type) -> T? {
        for name in names {
            for handle in [process, skyLight] {
                if let h = handle, let p = dlsym(h, name) { return unsafeBitCast(p, to: T.self) }
            }
        }
        return nil
    }

    private static let mainConnection = symbol(["CGSMainConnectionID", "SLSMainConnectionID"], MainConnectionFn.self)
    private static let copySpacesForWindows = symbol(["CGSCopySpacesForWindows", "SLSCopySpacesForWindows"], CopySpacesForWindowsFn.self)
    private static let copyManagedDisplaySpaces = symbol(["CGSCopyManagedDisplaySpaces", "SLSCopyManagedDisplaySpaces"], CopyManagedDisplaySpacesFn.self)
    private static let axGetWindow = symbol(["_AXUIElementGetWindow"], AXGetWindowFn.self)

    static var isAvailable: Bool {
        mainConnection != nil && copySpacesForWindows != nil && copyManagedDisplaySpaces != nil
    }

    /// Every Space on every display, by Space ID.
    static func all() -> [Int: Space] {
        guard let conn = mainConnection, let copy = copyManagedDisplaySpaces,
              let displays = copy(conn())?.takeRetainedValue() as? [[String: Any]] else { return [:] }
        var out: [Int: Space] = [:]
        for display in displays {
            var number = 0
            for s in display["Spaces"] as? [[String: Any]] ?? [] {
                guard let id = (s["ManagedSpaceID"] as? NSNumber)?.intValue ?? (s["id64"] as? NSNumber)?.intValue else { continue }
                number += 1
                out[id] = Space(id: id, number: number, fullScreen: (s["type"] as? NSNumber)?.intValue == 4)
            }
        }
        return out
    }

    /// Space IDs a window is on: empty for windows that aren't on any Space
    /// (hidden helper windows, background tabs), several for "All Desktops" windows.
    static func spaceIDs(for window: CGWindowID) -> [Int] {
        guard let conn = mainConnection, let copy = copySpacesForWindows else { return [] }
        let mask: Int32 = 0x7   // current + other + fullscreen Spaces
        guard let ids = copy(conn(), mask, [NSNumber(value: window)] as CFArray)?.takeRetainedValue() as? [NSNumber] else { return [] }
        return ids.map(\.intValue)
    }

    /// The CGWindowID behind an Accessibility window element.
    static func windowID(of element: AXUIElement) -> CGWindowID? {
        guard let get = axGetWindow else { return nil }
        var id: CGWindowID = 0
        return get(element, &id) == .success && id != 0 ? id : nil
    }
}
