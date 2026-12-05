import Foundation
import ZIPFoundation

/// Turns a downloaded zip (a release .zip asset or a GitHub Actions artifact) into the IPA(s) inside it.
/// Handles: zips that contain .ipa files, zips that ARE an IPA (Payload/…), zips with a bare .app folder
/// (re-packed into Payload/X.app → X.ipa) and one level of nested zips.
public enum IPAExtractor {
    public enum ExtractError: Error, LocalizedError {
        case notZip, noIPA
        public var errorDescription: String? {
            switch self {
            case .notZip: return "The download isn't a zip/IPA file (the link may need a login or has expired)."
            case .noIPA: return "There's no IPA (or iOS .app) inside that zip."
            }
        }
    }

    /// True when the file starts with the zip signature "PK".
    public static func isZip(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        return h.readData(ofLength: 2) == Data([0x50, 0x4B])
    }

    /// True when the zip is itself an installable IPA (has Payload/<name>.app/).
    public static func isIPA(_ url: URL) -> Bool {
        guard isZip(url), let archive = try? Archive(url: url, accessMode: .read) else { return false }
        for e in archive where e.path.hasPrefix("Payload/") && e.path.contains(".app/") { return true }
        return false
    }

    /// Extracts the IPA(s) into `folder`; returns the files written. `baseName` names IPAs re-packed from a .app.
    public static func extract(zip: URL, into folder: URL, baseName: String, depth: Int = 0) throws -> [URL] {
        guard isZip(zip) else { throw ExtractError.notZip }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let archive = try Archive(url: zip, accessMode: .read)
        let entries = Array(archive).filter { !$0.path.hasPrefix("__MACOSX") && !$0.path.contains("/__MACOSX/") }

        // 1. the zip is already an IPA
        if entries.contains(where: { $0.path.hasPrefix("Payload/") && $0.path.contains(".app/") }) {
            let dest = unique(folder.appendingPathComponent(safe(baseName) + ".ipa"))
            try fm.copyItem(at: zip, to: dest)
            return [dest]
        }

        // 2. .ipa files inside
        var out: [URL] = []
        for e in entries where e.type == .file && e.path.lowercased().hasSuffix(".ipa") {
            let dest = unique(folder.appendingPathComponent(safe((e.path as NSString).lastPathComponent)))
            _ = try archive.extract(e, to: dest)
            if isZip(dest) { out.append(dest) } else { try? fm.removeItem(at: dest) }
        }
        if !out.isEmpty { return out }

        // 3. a bare .app folder (common in CI artifacts) → Payload/X.app → X.ipa
        let appRoots = Set(entries.compactMap { e -> String? in
            guard let r = e.path.range(of: ".app/") else { return nil }
            let root = String(e.path[..<r.upperBound])
            return root.contains(".app/") && root.components(separatedBy: ".app/").count == 2 ? root : nil   // outermost .app only
        })
        if let root = appRoots.sorted(by: { $0.count < $1.count }).first {
            let work = fm.temporaryDirectory.appendingPathComponent("ipafinder-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: work) }
            let appName = ((root as NSString).lastPathComponent as NSString).deletingPathExtension
            let payloadApp = work.appendingPathComponent("Payload", isDirectory: true).appendingPathComponent(appName + ".app", isDirectory: true)
            try fm.createDirectory(at: payloadApp, withIntermediateDirectories: true)
            for e in entries where e.path.hasPrefix(root) {
                let rel = String(e.path.dropFirst(root.count))
                guard !rel.isEmpty else { continue }
                let dest = payloadApp.appendingPathComponent(rel)
                switch e.type {
                case .directory: try fm.createDirectory(at: dest, withIntermediateDirectories: true)
                default:
                    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    _ = try archive.extract(e, to: dest)
                }
            }
            let dest = unique(folder.appendingPathComponent(safe(appName.isEmpty ? baseName : appName) + ".ipa"))
            try fm.zipItem(at: work.appendingPathComponent("Payload", isDirectory: true), to: dest, shouldKeepParent: true)
            return [dest]
        }

        // 4. a zip inside the zip (one level)
        if depth == 0 {
            for e in entries where e.type == .file && e.path.lowercased().hasSuffix(".zip") {
                let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
                defer { try? fm.removeItem(at: tmp) }
                _ = try archive.extract(e, to: tmp)
                if let found = try? extract(zip: tmp, into: folder, baseName: baseName, depth: 1), !found.isEmpty { return found }
            }
        }
        throw ExtractError.noIPA
    }

    static func safe(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "App" : t
    }

    /// "App.ipa" → "App (2).ipa" when the name is taken.
    public static func unique(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        var i = 2
        while true {
            let u = url.deletingLastPathComponent().appendingPathComponent("\(base) (\(i))" + (ext.isEmpty ? "" : ".\(ext)"))
            if !fm.fileExists(atPath: u.path) { return u }
            i += 1
        }
    }
}
