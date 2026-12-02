// MacWindowLayoutMenuBar
// Created with assistance from Claude (https://claude.ai) by Anthropic.
// MIT License — see LICENSE file for details.

import Cocoa
import CoreGraphics

// MARK: - Displays

/// One connected display. A display configuration is the sorted set of these,
/// so the same monitors at a different resolution or arrangement count as a
/// different configuration with its own stored layout.
struct DisplayInfo: Codable, Equatable {
    let vendor: UInt32
    let model: UInt32
    let serial: UInt32
    let width: Int
    let height: Int
    let x: Int
    let y: Int
    let name: String

    var key: String { "\(vendor)-\(model)-\(serial)@\(width)x\(height)+\(x)+\(y)" }
}

enum Displays {
    /// Active displays, in global (top-left origin) coordinates, which are
    /// the same coordinates the Accessibility API uses for window frames.
    static func current() -> [DisplayInfo] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }

        var names: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                names[n.uint32Value] = screen.localizedName
            }
        }
        return ids.prefix(Int(count)).map { id in
            let b = CGDisplayBounds(id)
            return DisplayInfo(vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id),
                               serial: CGDisplaySerialNumber(id),
                               width: Int(b.width), height: Int(b.height), x: Int(b.origin.x), y: Int(b.origin.y),
                               name: names[id] ?? "Display \(id)")
        }.sorted { $0.key < $1.key }
    }

    static func configKey(_ displays: [DisplayInfo]) -> String {
        displays.map(\.key).joined(separator: "|")
    }

    static func describe(_ displays: [DisplayInfo]) -> String {
        displays.isEmpty ? "No displays" :
            displays.map { "\($0.name) \($0.width)×\($0.height)" }.joined(separator: " + ")
    }
}

// MARK: - Stored layouts

struct StoredWindow: Codable, Equatable {
    var bundleID: String
    var appName: String
    var title: String
    /// Position among the app's standard windows when stored (front to back).
    var index: Int
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

struct Layout: Codable {
    var key: String
    var displays: [DisplayInfo]
    var updated: Date
    var windows: [StoredWindow]
}

private struct LayoutFile: Codable {
    var version = 1
    var layouts: [Layout]
}

/// All stored layouts, one per display configuration, kept in
/// ~/Library/Application Support/MacWindowLayoutMenuBar/layouts.json
/// (plain JSON: back it up or edit it by hand if you like).
final class LayoutStore {
    static let shared = LayoutStore()

    private(set) var layouts: [String: Layout] = [:]
    let directory: URL
    var fileURL: URL { directory.appendingPathComponent("layouts.json") }

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("MacWindowLayoutMenuBar", isDirectory: true)
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let file = try? dec.decode(LayoutFile.self, from: data) else {
            NSLog("MacWindowLayoutMenuBar: could not parse \(fileURL.path); starting empty")
            return
        }
        layouts = Dictionary(file.layouts.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            let file = LayoutFile(layouts: layouts.values.sorted { $0.updated > $1.updated })
            try enc.encode(file).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("MacWindowLayoutMenuBar: save failed: \(error)")
        }
    }

    /// Adds `windows` to the layout for `displays`, first dropping the stored
    /// windows `replacing` returns true for.
    func store(_ windows: [StoredWindow], displays: [DisplayInfo], replacing: (StoredWindow) -> Bool) {
        let key = Displays.configKey(displays)
        var layout = layouts[key] ?? Layout(key: key, displays: displays, updated: Date(), windows: [])
        layout.windows.removeAll(where: replacing)
        layout.windows += windows
        layout.windows.sort { ($0.appName, $0.index) < ($1.appName, $1.index) }
        layout.displays = displays
        layout.updated = Date()
        layouts[key] = layout
        save()
    }

    func remove(key: String) {
        layouts[key] = nil
        save()
    }

    func removeApp(bundleID: String, key: String) {
        guard var layout = layouts[key] else { return }
        layout.windows.removeAll { $0.bundleID == bundleID }
        layouts[key] = layout.windows.isEmpty ? nil : layout
        save()
    }
}
