import Foundation
import SwiftUI
import UIKit

@MainActor
final class AppModel: ObservableObject {
    enum Tab: Hashable { case find, builds, history, settings }

    @Published var tab: Tab = .find
    @Published var input = ""
    @Published var isResolving = false
    @Published var step = ""
    @Published var result: ResolveResult?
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

    init() {
        builds.history = history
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
        if let kind = LinkClassifier.classify(text: q), case .search = kind { startSmartSearch(q) } else { resolve(q) }
    }

    private func startSmartSearch(_ q: String) {
        resolveTask?.cancel(); askTask?.cancel()
        isResolving = false; result = nil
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

    func clearSearch() { cancelResolve(); askTask?.cancel(); askRun += 1; isAsking = false; smart = nil; result = nil; input = "" }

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

    // MARK: actions on an IPA

    static func altStoreURL(_ c: IPACandidate, scheme: String = "altstore") -> URL? {
        var comps = URLComponents()
        comps.scheme = scheme
        comps.host = "install"
        comps.queryItems = [URLQueryItem(name: "url", value: c.downloadURL.absoluteString)]
        return comps.url
    }
}
