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
        if !input.isEmpty { resolve() }
    }

    func resolve(_ text: String? = nil) {
        if let text { input = text }
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        resolveTask?.cancel()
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

    /// ipafinder://open?url=<link>  (from the share extension) or ipafinder://<anything>
    func handleIncoming(_ url: URL) {
        guard url.scheme?.lowercased() == "ipafinder" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let link = items.first(where: { $0.name == "url" || $0.name == "q" })?.value, !link.isEmpty {
            resolve(link)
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
