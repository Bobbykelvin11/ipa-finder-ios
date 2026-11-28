import Foundation

/// Downloads IPAs into Documents/IPAs with progress.
@MainActor
final class DownloadManager: ObservableObject {
    @Published var progress: [URL: Double] = [:]
    @Published var errors: [URL: String] = [:]
    @Published private(set) var files: [URL] = []
    private var observations: [URL: NSKeyValueObservation] = [:]
    private var tasks: [URL: URLSessionDownloadTask] = [:]

    init() { refresh() }

    func refresh() {
        let fm = FileManager.default
        let list = (try? fm.contentsOfDirectory(at: Storage.ipaFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        files = list.filter { $0.pathExtension.lowercased() == "ipa" }.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
    }

    func localFile(for c: IPACandidate) -> URL? {
        let u = Storage.ipaFolder.appendingPathComponent(Self.safeName(c))
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    static func safeName(_ c: IPACandidate) -> String {
        var n = (c.fileName.removingPercentEncoding ?? c.fileName)
        if !n.lowercased().hasSuffix(".ipa") { n += ".ipa" }
        if n.count < 6 || n.lowercased() == ".ipa" { n = c.name + ".ipa" }
        return n.replacingOccurrences(of: "/", with: "-")
    }

    func download(_ c: IPACandidate) async throws -> URL {
        let key = c.downloadURL
        errors[key] = nil
        progress[key] = 0
        let dest = Storage.ipaFolder.appendingPathComponent(Self.safeName(c))
        var req = URLRequest(url: c.downloadURL)
        req.setValue("IPAFinder/1.0", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 120
        do {
            let file: URL = try await withCheckedThrowingContinuation { cont in
                let task = URLSession.shared.downloadTask(with: req) { tmp, resp, err in
                    if let err { cont.resume(throwing: err); return }
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
                    guard let tmp, (200..<300).contains(code) else {
                        cont.resume(throwing: NSError(domain: "IPAFinder", code: code, userInfo: [NSLocalizedDescriptionKey: "Download failed (HTTP \(code))."]))
                        return
                    }
                    do {
                        // must move before returning from the handler
                        let staged = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ipa")
                        try FileManager.default.moveItem(at: tmp, to: staged)
                        cont.resume(returning: staged)
                    } catch { cont.resume(throwing: error) }
                }
                observations[key] = task.progress.observe(\.fractionCompleted) { p, _ in
                    let f = p.fractionCompleted
                    Task { @MainActor in self.progress[key] = f }
                }
                tasks[key] = task
                task.resume()
            }
            try Self.checkZip(file)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: file, to: dest)
            cleanup(key)
            refresh()
            return dest
        } catch {
            cleanup(key)
            errors[key] = error.localizedDescription
            throw error
        }
    }

    func cancel(_ c: IPACandidate) { tasks[c.downloadURL]?.cancel(); cleanup(c.downloadURL) }

    private func cleanup(_ key: URL) {
        observations[key]?.invalidate(); observations[key] = nil; tasks[key] = nil; progress[key] = nil
    }

    /// An IPA is a zip file: catch HTML error pages saved as ".ipa".
    static func checkZip(_ u: URL) throws {
        let h = try FileHandle(forReadingFrom: u)
        defer { try? h.close() }
        let magic = h.readData(ofLength: 2)
        if magic != Data([0x50, 0x4B]) {
            throw NSError(domain: "IPAFinder", code: 1, userInfo: [NSLocalizedDescriptionKey: "That link didn't return an IPA file (it may need a login or has expired)."])
        }
    }

    func delete(_ u: URL) { try? FileManager.default.removeItem(at: u); refresh() }
}
