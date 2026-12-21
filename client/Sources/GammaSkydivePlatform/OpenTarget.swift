import AppKit
import Foundation

/// What `open "name"` means on this Mac: a plain folder or an app.
public enum OpenTarget: Equatable {
    case folder(path: String)
    case app(path: String)

    static let folders: [String: String] = [
        "home": "", "home folder": "", "desktop": "Desktop", "documents": "Documents",
        "downloads": "Downloads", "pictures": "Pictures", "music": "Music",
        "movies": "Movies", "public": "Public", "applications": "/Applications",
    ]

    static func appDirectories(home: String) -> [String] {
        ["/Applications", "/Applications/Utilities", "/System/Applications",
         "/System/Applications/Utilities", home + "/Applications"]
    }

    public static func resolve(_ name: String) -> OpenTarget? {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !n.contains("\0") else { return nil }

        let fm = FileManager.default
        func isFolder(_ p: String) -> Bool {
            var dir: ObjCBool = false
            return fm.fileExists(atPath: p, isDirectory: &dir) && dir.boolValue
                && !NSWorkspace.shared.isFilePackage(atPath: p)
        }
        func entries(_ dir: String) -> [String] {
            (try? fm.contentsOfDirectory(atPath: dir)) ?? []
        }

        let home = fm.homeDirectoryForCurrentUser.path
        if n.hasPrefix("/") || n == "~" || n.hasPrefix("~/") {
            let raw = n.hasPrefix("~") ? home + n.dropFirst() : n
            let path = (raw as NSString).standardizingPath
            return isFolder(path) ? .folder(path: path) : nil
        }
        let low = n.lowercased()
        if let sub = folders[low] {
            let path = sub.hasPrefix("/") ? sub : sub.isEmpty ? home : home + "/" + sub
            if isFolder(path) { return .folder(path: path) }
        }
        // A bare folder name: look one level under the usual places before
        // treating the argument as an application name.
        for root in [home, home + "/Desktop", home + "/Documents", home + "/Downloads"] {
            if isFolder(root + "/" + n) { return .folder(path: root + "/" + n) }
            if let hit = entries(root).first(where: { $0.lowercased() == low }),
               isFolder(root + "/" + hit) { return .folder(path: root + "/" + hit) }
        }
        guard !n.contains("/") else { return nil }
        let want = low.hasSuffix(".app") ? low : low + ".app"
        for dir in appDirectories(home: home) {
            if let hit = entries(dir).first(where: { $0.lowercased() == want }) {
                return .app(path: dir + "/" + hit)
            }
        }
        if let running = Apps.find(n), let url = running.bundleURL {
            return .app(path: url.path)
        }
        return nil
    }
}

public enum AppLauncher {
    /// Opens the app (or the folder in Finder) and waits up to 5 s.
    public static func open(_ target: OpenTarget, activate: Bool) -> String? {
        let ws = NSWorkspace.shared
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = activate
        let done = DispatchSemaphore(value: 0)
        var failed = false

        switch target {
        case .app(let path):
            ws.openApplication(at: URL(fileURLWithPath: path), configuration: cfg) { _, error in
                failed = error != nil
                done.signal()
            }
        case .folder(let path):
            guard let finder = ws.urlForApplication(withBundleIdentifier: "com.apple.finder") else {
                return "open_failed"
            }
            ws.open([URL(fileURLWithPath: path, isDirectory: true)],
                    withApplicationAt: finder, configuration: cfg) { _, error in
                failed = error != nil
                done.signal()
            }
        }

        if done.wait(timeout: .now() + 5) == .timedOut { return "open_timeout" }
        return failed ? "open_failed" : nil
    }
}
