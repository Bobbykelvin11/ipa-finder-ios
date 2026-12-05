import Foundation
import UserNotifications

/// One IPA Factory build the user started.
struct BuildJob: Codable, Identifiable, Hashable {
    var id: String              // build id (also in the run name and release tag)
    var option: BuildOption
    var title: String
    var started = Date()
    var runID: Int?
    var runURL: URL?
    var status = "requested"
    var conclusion: String?
    var fraction = 0.02
    var current = "Sending the build request…"
    var failedStep: String?
    var ipa: IPACandidate?
    var error: String?

    var isFinished: Bool { ipa != nil || error != nil || (status == "completed" && conclusion != "success") }
    var succeeded: Bool { ipa != nil }
}

@MainActor
final class BuildManager: ObservableObject {
    @Published private(set) var jobs: [BuildJob] = Storage.load([BuildJob].self, "builds.json") ?? []
    private var pollTask: Task<Void, Never>?
    var history: HistoryStore?
    /// Finished builds download their IPA into the app straight away.
    weak var downloads: DownloadManager?
    var tokenProvider: () -> String? = { Keychain.read() }
    var configProvider: () -> FactoryConfig = { FactoryConfig() }

    var active: [BuildJob] { jobs.filter { !$0.isFinished } }

    func client() -> FactoryClient {
        FactoryClient(config: configProvider(), http: URLSessionHTTPClient(), token: tokenProvider())
    }

    /// Starts a build and returns its id. Throws if GitHub refuses (bad token etc.).
    func start(_ option: BuildOption, title: String, scheme: String?) async throws -> String {
        let id = FactoryClient.newBuildID()
        try await client().start(option: option, buildID: id, scheme: scheme)
        var job = BuildJob(id: id, option: option, title: title)
        job.current = "Waiting for a free Mac…"
        jobs.insert(job, at: 0)
        persist()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        resume()
        return id
    }

    func job(_ id: String) -> BuildJob? { jobs.first { $0.id == id } }

    func remove(_ id: String) { jobs.removeAll { $0.id == id }; persist() }

    /// Polls GitHub every 8 s while any build is running (only while the app is open).
    func resume() {
        guard pollTask == nil, !active.isEmpty else { return }
        pollTask = Task { [weak self] in
            while let self, !Task.isCancelled, !self.active.isEmpty {
                await self.pollOnce()
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
            self?.pollTask = nil
        }
    }

    func pause() { pollTask?.cancel(); pollTask = nil }

    private func update(_ id: String, _ change: (inout BuildJob) -> Void) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[i])
    }

    func pollOnce() async {
        let c = client()
        for job in active {
            do {
                var run: FactoryRun?
                if let rid = job.runID { run = try await c.run(id: rid) } else { run = try await c.findRun(buildID: job.id) }
                guard let run else {
                    if Date().timeIntervalSince(job.started) > 300 {
                        update(job.id) { $0.error = FactoryError.runNotFound.localizedDescription }
                    }
                    continue
                }
                let steps = try await c.steps(runID: run.id)
                let p = FactoryClient.progress(steps: steps, run: run)
                update(job.id) {
                    $0.runID = run.id; $0.runURL = run.htmlURL; $0.status = run.status; $0.conclusion = run.conclusion
                    $0.fraction = p.fraction; $0.current = p.current; $0.failedStep = p.failedStep
                }
                if run.isDone {
                    if run.succeeded, let ipa = try await c.builtIPA(buildID: job.id, name: job.title) {
                        update(job.id) { $0.ipa = ipa; $0.current = "IPA ready" }
                        history?.add(HistoryItem(kind: .built, title: job.title, input: job.option.repoURL.absoluteString, candidate: ipa, runURL: run.htmlURL))
                        downloads?.start(ipa, title: job.title)
                        notify("✅ \(job.title) IPA is ready", "IPA Finder is downloading it now – it'll be in the Downloads tab.")
                    } else {
                        let why = run.succeeded ? "The build finished but no IPA was attached." :
                            (p.failedStep.map { "Failed at: \($0)." } ?? "The build \(run.conclusion ?? "failed").")
                        update(job.id) { $0.error = why + " Open the build log for details." }
                        history?.add(HistoryItem(kind: .failed, title: job.title, input: job.option.repoURL.absoluteString, runURL: run.htmlURL, detail: why))
                        notify("❌ \(job.title) build failed", why)
                    }
                }
            } catch {
                // network blips: keep polling; show the message
                update(job.id) { $0.current = "Reconnecting… (\(error.localizedDescription))" }
            }
        }
        persist()
    }

    private func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    private func persist() { Storage.save(jobs, "builds.json") }
}
