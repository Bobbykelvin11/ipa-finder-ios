import Foundation
import SwiftUI
import UIKit

@MainActor
final class AppModel: ObservableObject {
    enum Tab: Hashable { case find, downloads, builds, history, settings }

    @Published var tab: Tab = .find
    @Published var input = ""
    @Published var isResolving = false
    @Published var step = ""
    @Published var result: ResolveResult?
    /// A pasted / shared link being turned into a download, with its live log.
    @Published var fetch: FetchState?
    /// The AI search ("free video editor") – live snapshot while it runs, final ranked answer when done.
    @Published var smart: SmartSnapshot?
    @Published var isAsking = false
    @Published var hasGroqKey = Keychain.read(account: Keychain.groqAccount) != nil
    @Published var hasToken = Keychain.read() != nil
    @Published var factory: FactoryConfig = Storage.load(FactoryConfig.self, "factory.json") ?? FactoryConfig() {
        didSet { Storage.save(factory, "factory.json") }
    }
    @Published var sources: [AltSourceRef] = Storage.load([AltSourceRef].self, "sources.json") ?? AltSources.defaults {
        didSet { Storage.save(sources, "sources.json") }
    }

    let history = HistoryStore()
    let downloads = DownloadManager()
    let builds = BuildManager()
    private var resolveTask: Task<Void, Never>?
    private var askTask: Task<Void, Never>?
    private var askRun = 0
    private var fetchRun = 0

    init() {
        builds.history = history
        builds.downloads = downloads
        downloads.history = history
        builds.configProvider = { [weak self] in self?.factory ?? FactoryConfig() }
        builds.resume()
    }

    // MARK: search

    func pasteFromClipboard() {
        let pb = UIPasteboard.general
        if let u = pb.url { input = u.absoluteString }
        else if let s = pb.string { input = s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if !input.isEmpty { ask() }
    }

    func resolve(_ text: String? = nil) {
        if let text { input = text }
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        resolveTask?.cancel()
        askTask?.cancel(); askRun += 1; isAsking = false; smart = nil
        fetchRun += 1; fetch = nil
        isResolving = true
        result = nil
        step = "Starting…"
        tab = .find
        let resolver = Resolver(http: URLSessionHTTPClient(), githubToken: Keychain.read(), sources: sources)
        resolver.onStep = { [weak self] s in Task { @MainActor in self?.step = s } }
        resolveTask = Task {
            let r = await resolver.resolve(query)
            guard !Task.isCancelled else { return }
            self.result = r
            self.isResolving = false
            if r.title != "Site not supported" {
                self.history.add(HistoryItem(kind: .found, title: r.title, input: query, candidate: r.candidates.first,
                                             detail: r.candidates.isEmpty ? (r.buildOptions.isEmpty ? "Nothing found" : "Buildable from source") : "\(r.candidates.count) IPA(s) found"))
            }
        }
    }

    func cancelResolve() { resolveTask?.cancel(); isResolving = false }

    // MARK: Ask AI

    /// One box for everything: a link goes to the resolver, a plain-language need goes to the AI search. No extra taps.
    func ask(_ text: String? = nil) {
        if let text { input = text }
        let q = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if let kind = LinkClassifier.classify(text: q), case .search = kind { startSmartSearch(q) } else { fetchLink(q) }
    }

    // MARK: link → download (all inside the app)

    /// Turns any link into a download without leaving the app: GitHub links go through the GitHub IPA finder
    /// (releases → files in the repo → Actions builds), everything else through the resolver. When the right file
    /// is clear it starts downloading straight away; otherwise the choices are shown.
    func fetchLink(_ text: String) {
        input = text
        resolveTask?.cancel(); askTask?.cancel(); askRun += 1
        isAsking = false; smart = nil; result = nil; isResolving = false
        tab = .find
        let url = LinkClassifier.firstURL(in: text)
        var state = FetchState(link: url?.absoluteString ?? text)
        state.log = ["Reading the link…"]
        fetch = state
        fetchRun += 1
        let run = fetchRun
        let token = Keychain.read()
        let say: @Sendable (String) -> Void = { [weak self] line in
            Task { @MainActor in
                guard let self, self.fetchRun == run else { return }
                if self.fetch?.log.last != line { self.fetch?.log.append(line) }
            }
        }
        resolveTask = Task {
            if let url, let gh = GitHubLink.parse(url) {
                let finder = GitHubIPAFinder(http: URLSessionHTTPClient(), token: token)
                finder.onLog = say
                let found = await finder.find(gh)
                guard !Task.isCancelled, self.fetchRun == run else { return }
                self.fetch?.title = found.title
                self.fetch?.subtitle = found.subtitle ?? "\(found.owner)/\(found.repo)"
                self.fetch?.notes = found.notes
                self.fetch?.choices = found.files
                self.fetch?.needsToken = found.needsToken
                if found.rateLimited || found.repoMissing {
                    self.fetch?.running = false
                    return
                }
                if let pick = found.autoPick {
                    self.history.add(HistoryItem(kind: .found, title: found.title, input: text, candidate: pick, detail: "\(found.files.count) file(s) on GitHub"))
                    self.startFetchDownload(pick)
                    return
                }
                if !found.files.isEmpty {
                    say(found.files.count == 1 ? "Tap Download to get it." : "Found \(found.files.count) files – pick one.")
                    self.fetch?.running = false
                    return
                }
                say("No IPA on GitHub. Checking other sources and build options…")
            }
            // Not GitHub, or nothing on GitHub: the full resolver (App Store / Play / F-Droid / sources / build from source).
            let resolver = Resolver(http: URLSessionHTTPClient(), githubToken: token, sources: self.sources)
            resolver.onStep = say
            let r = await resolver.resolve(text)
            guard !Task.isCancelled, self.fetchRun == run else { return }
            self.result = r
            self.fetch?.title = r.title
            self.fetch?.subtitle = r.subtitle
            if r.title != "Site not supported" {
                self.history.add(HistoryItem(kind: .found, title: r.title, input: text, candidate: r.candidates.first,
                                             detail: r.candidates.isEmpty ? (r.buildOptions.isEmpty ? "Nothing found" : "Buildable from source") : "\(r.candidates.count) IPA(s) found"))
            }
            if let best = r.candidates.first, Self.autoDownloadable(best, kind: r.kind) {
                say("Best match: \(best.name) (\(best.trust.label)).")
                self.startFetchDownload(best)
            } else {
                say(r.candidates.isEmpty ? (r.buildOptions.isEmpty ? "No IPA found." : "No ready IPA – it can be built from source below.")
                                         : "Found \(r.candidates.count) IPA(s) – check them below.")
                self.fetch?.running = false
            }
        }
    }

    /// Only clear-cut files download by themselves: a direct IPA link, or the official / trusted-source IPA.
    static func autoDownloadable(_ c: IPACandidate, kind: LinkKind) -> Bool {
        if case .directIPA = kind { return true }
        return c.trust != .unofficial && c.expired != true && !c.needsToken
    }

    func startFetchDownload(_ c: IPACandidate) {
        if c.needsToken && !hasToken {
            fetch?.needsToken = true
            fetch?.log.append("This is a GitHub Actions build – add your GitHub token to download it.")
            fetch?.running = false
            return
        }
        if let done = downloads.item(for: c), done.state == .done, !done.fileURLs.isEmpty {
            fetch?.log.append("Already downloaded: \(done.files.joined(separator: ", ")).")
            fetch?.downloadID = done.id
            fetch?.running = false
            return
        }
        fetch?.log.append("Downloading \(c.fileName.removingPercentEncoding ?? c.fileName)\(c.sizeBytes.map { " (\($0.fileSize))" } ?? "")…")
        fetch?.downloadID = downloads.start(c, title: c.name)
        fetch?.running = false
    }

    func cancelFetch() {
        resolveTask?.cancel(); fetchRun += 1
        if var f = fetch { f.running = false; f.log.append("Stopped."); fetch = f }
    }

    /// Runs the same link again (e.g. after adding a token).
    func retryFetch() { if let f = fetch { fetchLink(f.link) } }

    private func startSmartSearch(_ q: String) {
        resolveTask?.cancel(); askTask?.cancel()
        isResolving = false; result = nil
        fetchRun += 1; fetch = nil
        askRun += 1
        let run = askRun
        smart = SmartSnapshot(query: q)
        isAsking = true
        tab = .find
        let http = URLSessionHTTPClient()
        let resolver = Resolver(http: http, githubToken: Keychain.read(), sources: sources)
        let engine = SmartSearch(resolver: resolver, planners: AIEngines.planners(http: http))
        askTask = Task {
            let done = await engine.run(q) { snap in
                Task { @MainActor in
                    guard self.askRun == run, self.smart?.finished != true else { return }
                    self.smart = snap
                }
            }
            guard self.askRun == run, !Task.isCancelled else { return }
            self.smart = done
            self.isAsking = false
            if !done.refused {
                let best = done.hits.first
                self.history.add(HistoryItem(kind: .found, title: "Ask AI: \(q)", input: q, candidate: best?.candidate,
                                             detail: done.hits.isEmpty ? "Nothing found" : "\(done.found) result(s) · best: \(best?.title ?? "")"))
            }
        }
    }

    func cancelAsk() {
        askTask?.cancel(); askRun += 1; isAsking = false
        if var s = smart { s.finished = true; smart = s }
    }

    func clearSearch() { cancelResolve(); fetchRun += 1; fetch = nil; askTask?.cancel(); askRun += 1; isAsking = false; smart = nil; result = nil; input = "" }

    // MARK: Groq key (optional)

    func saveGroqKey(_ k: String) {
        let t = k.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        _ = Keychain.save(t, account: Keychain.groqAccount)
        hasGroqKey = Keychain.read(account: Keychain.groqAccount) != nil
        objectWillChange.send()
    }

    func deleteGroqKey() {
        Keychain.delete(account: Keychain.groqAccount); hasGroqKey = false; objectWillChange.send()
    }

    func testGroqKey() async -> Result<Void, Error> {
        guard let k = Keychain.read(account: Keychain.groqAccount) else { return .failure(SmartError.noKey) }
        return await GroqPlanner(http: URLSessionHTTPClient(), apiKey: k).test()
    }

    /// ipafinder://open?url=<link>  (from the share extension) or ipafinder://<anything>
    func handleIncoming(_ url: URL) {
        guard url.scheme?.lowercased() == "ipafinder" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let link = items.first(where: { $0.name == "url" || $0.name == "q" })?.value, !link.isEmpty {
            ask(link)
        } else if url.host == "paste" {
            pasteFromClipboard()
        }
    }

    // MARK: token

    func saveToken(_ t: String) -> Bool {
        let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let ok = Keychain.save(trimmed)
        hasToken = Keychain.read() != nil
        return ok
    }

    func deleteToken() { Keychain.delete(); hasToken = false }

    func verifyToken() async -> Result<String, Error> {
        do {
            let login = try await FactoryClient(config: factory, http: URLSessionHTTPClient(), token: Keychain.read()).verify()
            return .success(login)
        } catch { return .failure(error) }
    }
}

/// The live state of a link being fetched (shown in the Find tab).
struct FetchState {
    var link: String
    var title = "Looking for the IPA…"
    var subtitle: String?
    var log: [String] = []
    var running = true
    var notes: [String] = []
    /// Files to choose from when it isn't clear which one is wanted.
    var choices: [IPACandidate] = []
    var needsToken = false
    var downloadID: UUID?
}
