// MacWindowLayoutMenuBar
// Created with assistance from Claude (https://claude.ai) by Anthropic.
// MIT License — see LICENSE file for details.

import Cocoa

// MARK: - Updater

/// Releases are published by .github/workflows/build.yml on every push to
/// main, tagged v<VERSION file>.<build> where build = git commit count
/// (also the app's CFBundleVersion). Installing runs that release's own
/// install.sh, the same script as the README one-liner.
enum Updater {
    static let repo = "baldwinsung/windowlayout-menubar"

    struct Release {
        let tag: String           // "v1.1.58"
        let build: Int            // 58
        let displayVersion: String // "1.1 (58)"
        let notes: String
        let pageURL: URL
    }

    static var currentBuild: Int {
        Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
    }
    static var currentDisplayVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        return "\(v) (\(currentBuild))"
    }

    struct UpdateError: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    static func latest(completion: @escaping (Result<Release, Error>) -> Void) {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!, timeoutInterval: 10)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MacWindowLayoutMenuBar/\(currentBuild)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, resp, err in
            if let err = err { return completion(.failure(err)) }
            if (resp as? HTTPURLResponse)?.statusCode == 404 {
                return completion(.failure(UpdateError("No public release found. While the GitHub repository is private, update with install.sh and the gh CLI, or build.sh (see the README).")))
            }
            guard (resp as? HTTPURLResponse)?.statusCode == 200, let data = data,
                  let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = j["tag_name"] as? String, let page = (j["html_url"] as? String).flatMap(URL.init(string:)) else {
                return completion(.failure(UpdateError("No release information from GitHub (HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)).")))
            }
            // v1.1.58 -> version 1.1, build 58
            var parts = tag.dropFirst(tag.hasPrefix("v") ? 1 : 0).split(separator: ".").map(String.init)
            guard parts.count >= 2, let build = Int(parts.removeLast()) else {
                return completion(.failure(UpdateError("Unexpected release tag \(tag).")))
            }
            let notes = (j["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            completion(.success(Release(tag: tag, build: build, displayVersion: "\(parts.joined(separator: ".")) (\(build))",
                                        notes: String(notes.prefix(600)), pageURL: page)))
        }.resume()
    }

    /// Downloads the release's install.sh, zip and .sha256 with URLSession
    /// (which follows the system proxy/PAC; a background curl wouldn't),
    /// then runs install.sh on the local zip. install.sh verifies the
    /// checksum, quits this app, swaps the bundle and relaunches it. If
    /// /Applications/MacWindowLayoutMenuBar.app isn't writable by this user (e.g.
    /// build.sh installed it with sudo), it runs through osascript's admin
    /// prompt; install.sh then hands ownership back so later updates don't ask.
    static func install(_ rel: Release, completion: @escaping (Error?) -> Void) {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("MacWindowLayoutMenuBar-update-\(rel.build)")
        try? FileManager.default.removeItem(at: dir)
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) } catch { return completion(error) }
        let base = "https://github.com/\(repo)/releases/download/\(rel.tag)/"
        let files = ["install.sh", "MacWindowLayoutMenuBar.zip", "MacWindowLayoutMenuBar.zip.sha256"]
        func fetch(_ i: Int) {
            guard i < files.count else { return run() }
            URLSession.shared.downloadTask(with: URL(string: base + files[i])!) { tmp, resp, err in
                if let err = err { return completion(err) }
                guard (resp as? HTTPURLResponse)?.statusCode == 200, let tmp = tmp else {
                    return completion(UpdateError("Download of \(files[i]) failed (HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0))."))
                }
                do { try FileManager.default.moveItem(at: tmp, to: dir.appendingPathComponent(files[i])) } catch { return completion(error) }
                fetch(i + 1)
            }.resume()
        }
        func run() {
            let app = "/Applications/MacWindowLayoutMenuBar.app"
            let fm = FileManager.default
            let writable = fm.isWritableFile(atPath: "/Applications") &&
                (!fm.fileExists(atPath: app) || fm.isWritableFile(atPath: app + "/Contents"))
            let q = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            let d = dir.path
            let cmd = "OPEN_AS_UID=\(getuid()) /bin/bash \(q(d + "/install.sh")) --zip \(q(d + "/MacWindowLayoutMenuBar.zip")) --sha256 \(q(d + "/MacWindowLayoutMenuBar.zip.sha256")) >\(q(d + "/install.log")) 2>&1"
            let p = Process()
            if writable {
                p.executableURL = URL(fileURLWithPath: "/bin/bash")
                p.arguments = ["-c", cmd]
            } else {
                let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = ["-e", "do shell script \"\(escaped)\" with administrator privileges"]
            }
            do { try p.run(); completion(nil) } catch { completion(error) }   // install.sh quits this app
        }
        fetch(0)
    }
}
