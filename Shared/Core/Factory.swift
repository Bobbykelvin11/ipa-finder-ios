import Foundation

/// Talks to the user's own "ipa-factory" GitHub repo: starts a build, follows it, finds the IPA.
public struct FactoryConfig: Codable, Hashable, Sendable {
    public var owner: String
    public var repo: String
    public var workflow: String
    public var branch: String
    public init(owner: String = "Bobbykelvin11", repo: String = "ipa-factory", workflow: String = "build-ipa.yml", branch: String = "main") {
        self.owner = owner; self.repo = repo; self.workflow = workflow; self.branch = branch
    }
    public var repoURL: URL { URL(string: "https://github.com/\(owner)/\(repo)")! }
}

public struct FactoryRun: Hashable, Sendable {
    public var id: Int
    public var status: String        // queued, in_progress, completed, waiting, requested, pending
    public var conclusion: String?   // success, failure, cancelled, timed_out…
    public var htmlURL: URL?
    public var title: String
    public var isDone: Bool { status == "completed" }
    public var succeeded: Bool { conclusion == "success" }
}

public struct FactoryStep: Hashable, Sendable {
    public var name: String
    public var status: String
    public var conclusion: String?
}

public struct FactoryProgress: Hashable, Sendable {
    public var fraction: Double
    public var current: String
    public var failedStep: String?
}

public enum FactoryError: Error, LocalizedError {
    case noToken
    case badToken(String)
    case dispatch(Int, String)
    case runNotFound
    public var errorDescription: String? {
        switch self {
        case .noToken: return "Add your GitHub token in Settings first – it lets IPA Finder start builds in your ipa-factory repo."
        case .badToken(let m): return m
        case let .dispatch(c, m):
            if c == 404 { return "GitHub couldn't find the build workflow (HTTP 404). Check the factory repo name in Settings, and that your token has access to it." }
            if c == 403 || c == 401 { return "Your token isn't allowed to start builds (HTTP \(c)). Give it Actions: Read and write and Contents: Read and write on ipa-factory. \(m)" }
            return "Couldn't start the build (HTTP \(c)). \(m)"
        case .runNotFound: return "The build was started but didn't show up yet. Open the factory's Actions page to check it."
        }
    }
}

public struct FactoryClient: Sendable {
    public var config: FactoryConfig
    public var api: GitHubAPI

    public init(config: FactoryConfig, http: HTTPClient, token: String?) {
        self.config = config
        self.api = GitHubAPI(http: http, token: token)
    }

    var repoPath: String { "/repos/\(config.owner.pathEsc)/\(config.repo.pathEsc)" }

    /// Short random id that ties the app's request to the workflow run (it goes into the run name) and the release tag.
    public static func newBuildID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(10))
    }

    public static func releaseTag(for buildID: String) -> String { "build-\(buildID)" }

    public func dispatchRequest(option: BuildOption, buildID: String, scheme: String?) throws -> HTTPRequest {
        var inputs: [String: String] = [
            "repo_url": option.repoURL.absoluteString,
            "build_id": buildID,
        ]
        if let ref = option.ref, !ref.isEmpty { inputs["ref"] = ref }
        if let s = scheme?.trimmingCharacters(in: .whitespaces), !s.isEmpty { inputs["scheme"] = s }
        if let p = option.projectPath, !p.isEmpty { inputs["project_path"] = p }
        if let t = option.projectType { inputs["project_type"] = t.rawValue }
        let body = try JSONSerialization.data(withJSONObject: ["ref": config.branch, "inputs": inputs], options: [.sortedKeys])
        return api.request("\(repoPath)/actions/workflows/\(config.workflow.pathEsc)/dispatches", method: "POST", body: body)
    }

    /// Checks the token can see the factory repo and push to it.
    public func verify() async throws -> String {
        guard api.token != nil else { throw FactoryError.noToken }
        let user = try await api.get("/user")
        let login = (try? JSONSerialization.jsonObject(with: user.data) as? [String: Any])?["login"] as? String
        if user.status == 401 { throw FactoryError.badToken("GitHub says this token is invalid or expired. Create a new one (see the steps below).") }
        let r = try await api.get(repoPath)
        if r.status == 404 { throw FactoryError.badToken("The token can't see \(config.owner)/\(config.repo). When creating it, choose Only select repositories → \(config.repo).") }
        guard r.ok else { throw FactoryError.badToken("GitHub answered HTTP \(r.status) for the factory repo.") }
        let perms = (try? JSONSerialization.jsonObject(with: r.data) as? [String: Any])?["permissions"] as? [String: Bool]
        if perms?["push"] == false { throw FactoryError.badToken("The token can read \(config.repo) but can't write to it. Set Contents and Actions to Read and write.") }
        let wf = try await api.get("\(repoPath)/actions/workflows/\(config.workflow.pathEsc)")
        if wf.status == 404 { throw FactoryError.badToken("The token works, but \(config.workflow) wasn't found in \(config.repo) (or the token lacks Actions access).") }
        return login ?? config.owner
    }

    public func start(option: BuildOption, buildID: String, scheme: String?) async throws {
        guard api.token != nil else { throw FactoryError.noToken }
        let r = try await api.http.send(dispatchRequest(option: option, buildID: buildID, scheme: scheme))
        guard r.status == 204 || r.ok else { throw FactoryError.dispatch(r.status, api.message(r)) }
    }

    public static func matchRun(_ data: Data, buildID: String) -> FactoryRun? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let runs = obj["workflow_runs"] as? [[String: Any]] else { return nil }
        for r in runs {
            let title = (r["display_title"] as? String) ?? (r["name"] as? String) ?? ""
            if title.contains(buildID) { return run(r) }
        }
        return nil
    }

    static func run(_ r: [String: Any]) -> FactoryRun? {
        guard let id = (r["id"] as? NSNumber)?.intValue else { return nil }
        return FactoryRun(id: id, status: r["status"] as? String ?? "queued", conclusion: r["conclusion"] as? String,
                          htmlURL: (r["html_url"] as? String).flatMap(URL.init(string:)),
                          title: (r["display_title"] as? String) ?? "")
    }

    public func findRun(buildID: String) async throws -> FactoryRun? {
        let r = try await api.get("\(repoPath)/actions/workflows/\(config.workflow.pathEsc)/runs?event=workflow_dispatch&per_page=30")
        guard r.ok else { return nil }
        return Self.matchRun(r.data, buildID: buildID)
    }

    public func run(id: Int) async throws -> FactoryRun? {
        let r = try await api.get("\(repoPath)/actions/runs/\(id)")
        guard r.ok, let obj = try? JSONSerialization.jsonObject(with: r.data) as? [String: Any] else { return nil }
        return Self.run(obj)
    }

    public static func parseSteps(_ data: Data) -> [FactoryStep] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let jobs = obj["jobs"] as? [[String: Any]] else { return [] }
        var out: [FactoryStep] = []
        for j in jobs {
            for s in (j["steps"] as? [[String: Any]]) ?? [] {
                out.append(FactoryStep(name: s["name"] as? String ?? "", status: s["status"] as? String ?? "", conclusion: s["conclusion"] as? String))
            }
        }
        return out
    }

    /// Typical number of steps in build-ipa.yml (used before GitHub lists them).
    public static let expectedSteps = 14

    public static func progress(steps: [FactoryStep], run: FactoryRun?) -> FactoryProgress {
        if run?.isDone == true {
            let failed = steps.first { $0.conclusion == "failure" }?.name
            return FactoryProgress(fraction: 1, current: run?.succeeded == true ? "Finished" : "Stopped", failedStep: failed)
        }
        guard !steps.isEmpty else {
            return FactoryProgress(fraction: run == nil ? 0.02 : 0.05, current: run?.status == "in_progress" ? "Starting a Mac…" : "Waiting for a free Mac…", failedStep: nil)
        }
        let total = max(steps.count, expectedSteps)
        let done = steps.filter { $0.status == "completed" }.count
        let current = steps.first { $0.status == "in_progress" }?.name ?? steps.last { $0.status == "completed" }?.name ?? "Working…"
        // the compile step is the long one: give it most of the bar
        var f = Double(done) / Double(total)
        if current.lowercased().contains("build") { f = max(f, 0.5) }
        return FactoryProgress(fraction: min(0.97, max(0.06, f)), current: current, failedStep: steps.first { $0.conclusion == "failure" }?.name)
    }

    public func steps(runID: Int) async throws -> [FactoryStep] {
        let r = try await api.get("\(repoPath)/actions/runs/\(runID)/jobs")
        return r.ok ? Self.parseSteps(r.data) : []
    }

    /// The IPA attached to release "build-<id>".
    public func builtIPA(buildID: String, name: String) async throws -> IPACandidate? {
        guard let rel = try await api.release(config.owner, config.repo, tag: Self.releaseTag(for: buildID)) else { return nil }
        guard let a = rel.assets.first(where: { $0.name.lowercased().hasSuffix(".ipa") }), let u = URL(string: a.browser_download_url) else { return nil }
        return IPACandidate(name: name, version: rel.tag_name, fileName: a.name, downloadURL: u, sizeBytes: a.size,
                            source: .factoryBuild, sourceLabel: "Built by your IPA Factory", trust: .official,
                            pageURL: rel.html_url.flatMap(URL.init(string:)), published: rel.published_at.map { String($0.prefix(10)) })
    }

    public var actionsURL: URL { URL(string: "https://github.com/\(config.owner)/\(config.repo)/actions")! }
}
