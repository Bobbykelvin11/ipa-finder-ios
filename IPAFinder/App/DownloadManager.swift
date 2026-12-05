import Foundation
import UserNotifications

/// One file download the user started (or the app started for them).
struct DownloadItem: Codable, Identifiable, Hashable {
    enum State: String, Codable { case queued, downloading, extracting, done, failed, cancelled }
    var id = UUID()
    var created = Date()
    var title: String
    var candidate: IPACandidate
    var state: State = .queued
    var received: Int64 = 0
    var expected: Int64 = 0
    /// Bytes per second, smoothed.
    var speed: Double = 0
    var log: [String] = []
    var error: String?
    /// IPA file names saved in Documents/IPAs.
    var files: [String] = []
    var resumable = false

    var isActive: Bool { state == .queued || state == .downloading || state == .extracting }
    var fraction: Double? { expected > 0 ? min(1, Double(received) / Double(expected)) : nil }
    var fileURLs: [URL] {
        files.map { Storage.ipaFolder.appendingPathComponent($0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// Downloads IPAs inside the app with a background URLSession: keeps going when you switch apps, can be
/// cancelled and resumed, shows speed and size, unzips release zips / Actions artifacts, and saves the IPA in
/// Documents/IPAs (visible in the Files app). Never hands a download to Safari or another app.
@MainActor
final class DownloadManager: ObservableObject {
    static let sessionID = "com.bobbymedia.ipafinder.downloads"
    /// Set by the AppDelegate when iOS wakes the app to finish background downloads.
    static var backgroundCompletion: (() -> Void)?

    @Published private(set) var items: [DownloadItem] = Storage.load([DownloadItem].self, "downloads.json") ?? []
    /// Every .ipa in Documents/IPAs (including ones from older versions or copied in via Files).
    @Published private(set) var files: [URL] = []

    weak var history: HistoryStore?
    var tokenProvider: () -> String? = { Keychain.read() }

    private let bridge = SessionBridge()
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        cfg.sessionSendsLaunchEvents = true
        cfg.isDiscretionary = false
        cfg.allowsCellularAccess = true
        cfg.timeoutIntervalForResource = 60 * 60 * 6
        cfg.httpAdditionalHeaders = ["User-Agent": "IPAFinder/1.2"]
        return URLSession(configuration: cfg, delegate: bridge, delegateQueue: nil)
    }()
    private var tasks: [UUID: URLSessionDownloadTask] = [:]
    private var lastTick: [UUID: (Date, Int64)] = [:]
    private var lastSave = Date.distantPast

    init() {
        bridge.manager = self
        refresh()
        reconnect()
    }

    // MARK: queries

    func item(_ id: UUID) -> DownloadItem? { items.first { $0.id == id } }

    /// The newest download of exactly this file URL (different versions / apps with the same file name don't mix).
    func item(for c: IPACandidate) -> DownloadItem? { items.first { $0.candidate.downloadURL == c.downloadURL } }

    func localFile(for c: IPACandidate) -> URL? {
        items.first { $0.candidate.downloadURL == c.downloadURL && $0.state == .done && !$0.fileURLs.isEmpty }?.fileURLs.first
    }

    var active: [DownloadItem] { items.filter(\.isActive) }

    func refresh() {
        let fm = FileManager.default
        let list = (try? fm.contentsOfDirectory(at: Storage.ipaFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        files = list.filter { $0.pathExtension.lowercased() == "ipa" }.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
    }

    /// The download that produced this file, if any.
    func owner(of file: URL) -> DownloadItem? { items.first { $0.files.contains(file.lastPathComponent) } }

    // MARK: actions

    /// Starts (or restarts) downloading a candidate in the app. Returns the download's id.
    @discardableResult
    func start(_ c: IPACandidate, title: String? = nil) -> UUID {
        if let existing = item(for: c), existing.isActive { return existing.id }
        var item = DownloadItem(title: title ?? c.name, candidate: c)
        item.log = ["Queued \(c.fileName.removingPercentEncoding ?? c.fileName)"]
        items.insert(item, at: 0)
        if items.count > 100 { items.removeLast(items.count - 100) }
        persist(force: true)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        launch(item.id, resumeData: nil)
        return item.id
    }

    func cancel(_ id: UUID) {
        guard let t = tasks[id] else {
            update(id) { $0.state = .cancelled; $0.log.append("Cancelled") }
            return
        }
        // keeps what was downloaded so Retry continues from there
        t.cancel { [weak self] data in
            Task { @MainActor in
                guard let self else { return }
                if let data { self.saveResume(id, data) }
                self.tasks[id] = nil
                self.update(id) {
                    $0.state = .cancelled; $0.speed = 0; $0.resumable = data != nil
                    $0.log.append(data != nil ? "Paused – tap Retry to continue" : "Cancelled")
                }
            }
        }
    }

    func retry(_ id: UUID) {
        guard let it = item(id), !it.isActive else { return }
        update(id) { $0.state = .queued; $0.error = nil; $0.speed = 0; $0.log.append("Trying again…") }
        launch(id, resumeData: loadResume(id))
    }

    func remove(_ id: UUID) {
        tasks[id]?.cancel(); tasks[id] = nil
        dropResume(id)
        items.removeAll { $0.id == id }
        persist(force: true)
    }

    func delete(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
        for i in items.indices where items[i].files.contains(file.lastPathComponent) {
            items[i].files.removeAll { $0 == file.lastPathComponent }
        }
        persist(force: true)
        refresh()
    }

    func clearFinished() {
        items.removeAll { !$0.isActive && ($0.state != .done || $0.fileURLs.isEmpty) }
        persist(force: true)
    }

    // MARK: starting a task

    private func launch(_ id: UUID, resumeData: Data?) {
        guard let it = item(id) else { return }
        let c = it.candidate
        if c.expired == true {
            fail(id, "This GitHub Actions build has expired (GitHub deletes them after a while). Start a new build instead.")
            return
        }
        Task {
            do {
                let task: URLSessionDownloadTask
                if let resumeData {
                    log(id, "Continuing from \(it.received.fileSize)…")
                    task = session.downloadTask(withResumeData: resumeData)
                } else {
                    let req = try await request(for: c, id: id)
                    log(id, "Downloading from \(req.url?.host ?? "the web")…")
                    task = session.downloadTask(with: req)
                }
                dropResume(id)
                task.taskDescription = id.uuidString
                tasks[id] = task
                lastTick[id] = (Date(), 0)
                update(id) { $0.state = .downloading; if resumeData == nil { $0.received = 0 } }
                task.resume()
            } catch {
                fail(id, error.localizedDescription)
            }
        }
    }

    /// Plain files download directly. Actions artifacts need the token: GitHub answers with a short-lived signed
    /// link, which is then downloaded without the token.
    private func request(for c: IPACandidate, id: UUID) async throws -> URLRequest {
        guard c.kind == .artifact else { return URLRequest(url: c.downloadURL) }
        guard let token = tokenProvider() else { throw DownloadError.needsToken }
        log(id, "Asking GitHub for the Actions build download…")
        var req = URLRequest(url: c.downloadURL)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let noRedirect = NoRedirect()
        let s = URLSession(configuration: .ephemeral, delegate: noRedirect, delegateQueue: nil)
        defer { s.finishTasksAndInvalidate() }
        let (_, resp) = try await s.data(for: req)
        let http = resp as? HTTPURLResponse
        switch http?.statusCode ?? 0 {
        case 300..<400:
            guard let loc = http?.value(forHTTPHeaderField: "Location"), let u = URL(string: loc) else { throw DownloadError.http(302) }
            return URLRequest(url: u)
        case 401: throw DownloadError.badToken
        case 403: throw DownloadError.message("GitHub refused (403). Your token may not have access to this repo, or the rate limit was hit.")
        case 404: throw DownloadError.message("That Actions build isn't available any more (404).")
        case 410: throw DownloadError.message("This Actions build has expired.")
        case let code: throw DownloadError.http(code)
        }
    }

    /// Picks up downloads that kept running while the app was closed.
    private func reconnect() {
        session.getAllTasks { [weak self] list in
            Task { @MainActor in
                guard let self else { return }
                var alive = Set<UUID>()
                for t in list {
                    guard let d = t as? URLSessionDownloadTask, let s = t.taskDescription, let id = UUID(uuidString: s), self.item(id) != nil else { continue }
                    self.tasks[id] = d
                    alive.insert(id)
                }
                for it in self.items where it.isActive && !alive.contains(it.id) && it.state != .extracting {
                    let canResume = self.loadResume(it.id) != nil
                    self.update(it.id) {
                        $0.state = .failed; $0.speed = 0; $0.resumable = canResume
                        $0.error = "The download stopped when the app was closed."
                    }
                }
                self.persist(force: true)
            }
        }
    }

    // MARK: session events (from SessionBridge)

    fileprivate func progress(_ id: UUID, written: Int64, expected: Int64) {
        let now = Date()
        update(id) { it in
            it.state = .downloading
            it.received = written
            if expected > 0 { it.expected = expected } else if let s = it.candidate.sizeBytes { it.expected = max(s, written) }
            if let tick = lastTick[id], now.timeIntervalSince(tick.0) >= 0.5 {
                let inst = Double(written - tick.1) / now.timeIntervalSince(tick.0)
                it.speed = it.speed == 0 ? inst : it.speed * 0.6 + inst * 0.4
                lastTick[id] = (now, written)
            } else if lastTick[id] == nil { lastTick[id] = (now, written) }
        }
        persist()
    }

    fileprivate func finished(_ id: UUID, staged: URL?, status: Int, error: Error?, resumeData: Data?) {
        tasks[id] = nil
        lastTick[id] = nil
        guard let it = item(id), it.state != .cancelled else { if let staged { try? FileManager.default.removeItem(at: staged) }; return }
        if let error {
            // Cancel / Remove handle their own state.
            if (error as NSError).code == NSURLErrorCancelled { return }
            if let resumeData { saveResume(id, resumeData) }
            fail(id, "Network error: \(error.localizedDescription)", resumable: resumeData != nil)
            return
        }
        guard let staged else { fail(id, "The download didn't produce a file."); return }
        guard (200..<300).contains(status) else {
            try? FileManager.default.removeItem(at: staged)
            fail(id, DownloadError.http(status).localizedDescription)
            return
        }
        let size = (try? staged.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? it.received
        update(id) { $0.state = .extracting; $0.speed = 0; $0.received = size; $0.expected = size; $0.log.append("Downloaded \(size.fileSize). Checking the file…") }
        let c = it.candidate
        Task.detached(priority: .userInitiated) {
            let result = Result { try DownloadManager.store(staged, candidate: c) }
            try? FileManager.default.removeItem(at: staged)
            await MainActor.run { self.stored(id, result) }
        }
    }

    /// Moves a plain IPA into Documents/IPAs, or unzips the IPA(s) out of a zip / Actions artifact.
    nonisolated static func store(_ file: URL, candidate c: IPACandidate) throws -> [URL] {
        guard IPAExtractor.isZip(file) else { throw DownloadError.notIPA }
        let folder = Storage.ipaFolder
        if IPAExtractor.isIPA(file) {
            var name = (c.fileName.removingPercentEncoding ?? c.fileName).replacingOccurrences(of: "/", with: "-")
            if c.kind != .ipa || !name.lowercased().hasSuffix(".ipa") {
                name = (name as NSString).deletingPathExtension
                if name.count < 2 { name = c.name }
                name += ".ipa"
            }
            let dest = IPAExtractor.unique(folder.appendingPathComponent(name))
            try FileManager.default.copyItem(at: file, to: dest)
            return [dest]
        }
        // a zip that isn't itself an IPA: look inside
        return try IPAExtractor.extract(zip: file, into: folder, baseName: c.name)
    }

    private func stored(_ id: UUID, _ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            update(id) {
                $0.state = .done; $0.files = urls.map(\.lastPathComponent); $0.error = nil; $0.resumable = false
                if $0.candidate.kind != .ipa { $0.log.append("Unzipped the IPA") }
                for u in urls { $0.log.append("Saved \(u.lastPathComponent) – Files › On My iPhone › IPA Finder › IPAs") }
            }
            refresh()
            if let it = item(id) {
                history?.add(HistoryItem(kind: .downloaded, title: it.title, input: it.candidate.downloadURL.absoluteString,
                                         candidate: it.candidate, localFileName: it.files.first))
                notify("⬇️ \(it.title) downloaded", "\(it.files.joined(separator: ", ")) is in IPA Finder → Downloads.")
            }
        case .failure(let e):
            fail(id, e.localizedDescription)
        }
    }

    // MARK: helpers

    private func fail(_ id: UUID, _ message: String, resumable: Bool = false) {
        update(id) { $0.state = .failed; $0.error = message; $0.speed = 0; $0.resumable = resumable; $0.log.append(message) }
        persist(force: true)
    }

    private func log(_ id: UUID, _ s: String) { update(id) { $0.log.append(s) } }

    private func update(_ id: UUID, _ change: (inout DownloadItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
        if items[i].log.count > 40 { items[i].log.removeFirst(items[i].log.count - 40) }
    }

    private func persist(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastSave) > 2 else { return }
        lastSave = Date()
        Storage.save(items, "downloads.json")
    }

    private func resumeURL(_ id: UUID) -> URL { Storage.support.appendingPathComponent("resume-\(id.uuidString).dat") }
    private func saveResume(_ id: UUID, _ d: Data) { try? d.write(to: resumeURL(id)) }
    private func loadResume(_ id: UUID) -> Data? { try? Data(contentsOf: resumeURL(id)) }
    private func dropResume(_ id: UUID) { try? FileManager.default.removeItem(at: resumeURL(id)) }

    private func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}

enum DownloadError: Error, LocalizedError {
    case needsToken, badToken, notIPA, http(Int), message(String)
    var errorDescription: String? {
        switch self {
        case .needsToken: return GitHubIPAFinder.tokenNote
        case .badToken: return "GitHub didn't accept your token (401). Check it in Settings → GitHub token."
        case .notIPA: return "That link didn't return an IPA or zip file (it may need a login or has expired)."
        case .http(let c): return "The server answered HTTP \(c) instead of the file."
        case .message(let m): return m
        }
    }
}

/// URLSession delegate. Runs on URLSession's queue, so the finished file is moved synchronously before it's deleted.
private final class SessionBridge: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    weak var manager: DownloadManager?
    private let lock = NSLock()
    private var staged: [Int: URL] = [:]

    private func id(_ t: URLSessionTask) -> UUID? { t.taskDescription.flatMap(UUID.init(uuidString:)) }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = id(downloadTask) else { return }
        Task { @MainActor [weak manager] in manager?.progress(id, written: totalBytesWritten, expected: totalBytesExpectedToWrite) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(UUID().uuidString)
        if (try? FileManager.default.moveItem(at: location, to: dest)) != nil {
            lock.lock(); staged[downloadTask.taskIdentifier] = dest; lock.unlock()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let file = staged.removeValue(forKey: task.taskIdentifier); lock.unlock()
        guard let id = id(task) else { if let file { try? FileManager.default.removeItem(at: file) }; return }
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        let resume = (error as NSError?)?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        Task { @MainActor [weak manager] in
            manager?.finished(id, staged: file, status: status, error: error, resumeData: resume)
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            DownloadManager.backgroundCompletion?()
            DownloadManager.backgroundCompletion = nil
        }
    }
}

/// Stops at the first redirect so the signed artifact link can be read (and downloaded without the token).
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
