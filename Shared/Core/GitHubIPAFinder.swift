import Foundation

public struct GHActionsRun: Decodable, Hashable, Sendable {
    public var id: Int
    public var name: String?
    public var display_title: String?
    public var html_url: String?
    public var head_branch: String?
    public var created_at: String?
}

public struct GHArtifact: Decodable, Hashable, Sendable {
    public struct Run: Decodable, Hashable, Sendable { public var id: Int?; public var head_branch: String? }
    public var id: Int
    public var name: String
    public var size_in_bytes: Int64?
    public var expired: Bool?
    public var created_at: String?
    public var workflow_run: Run?
}

/// What was found for a GitHub link.
public struct IPAFind: Sendable {
    public var owner: String
    public var repo: String
    public var title: String
    public var subtitle: String?
    public var files: [IPACandidate] = []
    /// Set when it's clear which file the user wants – the app starts downloading it straight away.
    public var autoPick: IPACandidate?
    public var notes: [String] = []
    public var needsToken = false
    public var rateLimited = false
    public var repoMissing = false

    public init(owner: String, repo: String) { self.owner = owner; self.repo = repo; self.title = repo }
}

/// Finds IPA files behind any GitHub link: release assets (.ipa, or .zip with an IPA inside), .ipa files committed
/// to the repo, raw/blob links, and GitHub Actions artifacts.
public final class GitHubIPAFinder: @unchecked Sendable {
    public let github: GitHubAPI
    public var onLog: (@Sendable (String) -> Void)?

    public init(http: HTTPClient, token: String? = nil) {
        github = GitHubAPI(http: http, token: token)
    }

    func log(_ s: String) { onLog?(s) }

    public static let tokenNote = "GitHub only lets signed-in users download Actions builds. Add a free GitHub token in Settings → GitHub token (one time), then try again."

    // MARK: name rules

    static let otherPlatforms = ["visionos", "tvos", "watchos", "macos", "-mac.", "_mac.", "catalyst", "android", ".apk", "windows", "linux"]

    /// An iPhone IPA (not tvOS / visionOS / macOS builds, not tweaked copies).
    public static func isPhoneIPA(_ name: String) -> Bool {
        let l = name.lowercased()
        return l.hasSuffix(".ipa") && !otherPlatforms.contains { l.contains($0) } && !Blocklist.isSuspicious(name)
    }

    /// A .zip release asset that probably has an IPA inside ("App-ipa.zip", "MyApp-iOS.zip", "Payload.zip").
    public static func isZipWithIPA(_ name: String) -> Bool {
        let l = name.lowercased()
        guard l.hasSuffix(".zip"), !Blocklist.isSuspicious(name) else { return false }
        if ["dsym", "symbols", "source", "src", "docs", "debug-symbols"].contains(where: { l.contains($0) }) { return false }
        if otherPlatforms.contains(where: { l.contains($0) }) { return false }
        return ["ipa", "ios", "iphone", "payload", "unsigned"].contains { l.contains($0) }
    }

    /// Actions artifact names worth offering (skips logs, test results, symbols…).
    public static func isUsefulArtifact(_ name: String) -> Bool {
        let l = name.lowercased()
        if ["log", "dsym", "symbol", "test", "coverage", "report", "cache", "sbom", "lint", "screenshot"].contains(where: { l.contains($0) }) { return false }
        if otherPlatforms.contains(where: { l.contains($0) }) && !l.contains("ios") { return false }
        return !Blocklist.isSuspicious(name)
    }

    static func preferArtifact(_ name: String) -> Bool {
        let l = name.lowercased()
        return ["ipa", "ios", "iphone", "app"].contains { l.contains($0) }
    }

    // MARK: entry point

    public func find(_ link: GitHubLink) async -> IPAFind {
        var f = IPAFind(owner: link.owner, repo: link.repo)
        do {
            try await run(link, into: &f)
        } catch HTTPError.rateLimited {
            f.rateLimited = true
            f.notes.append(HTTPError.rateLimited.errorDescription!)
            log("GitHub's free hourly limit was reached.")
        } catch {
            f.notes.append("GitHub didn't answer: \(error.localizedDescription)")
            log("GitHub error: \(error.localizedDescription)")
        }
        var seen = Set<String>()
        f.files = f.files.filter { !Blocklist.isBlocked(url: $0.downloadURL) && seen.insert($0.downloadURL.absoluteString).inserted }
        if f.files.contains(where: { $0.needsToken }) && github.token == nil { f.needsToken = true }
        if f.needsToken, !f.notes.contains(Self.tokenNote) { f.notes.append(Self.tokenNote) }
        return f
    }

    func run(_ link: GitHubLink, into f: inout IPAFind) async throws {
        switch link {
        case let .asset(o, r, tag, file, url):
            let name = (file as NSString).lastPathComponent
            if name.lowercased().hasSuffix(".ipa") {
                log("Direct release file: \(name)")
                let c = IPACandidate(name: r, version: tag, fileName: name, downloadURL: url, source: .githubRelease,
                                     sourceLabel: "GitHub release · \(o)/\(r)", trust: .official,
                                     pageURL: URL(string: "https://github.com/\(o)/\(r)/releases/tag/\(tag)"))
                f.files = [c]; f.autoPick = c
                return
            }
            if name.lowercased().hasSuffix(".zip") {
                log("Release zip: \(name) – the IPA will be unzipped after download")
                let c = IPACandidate(name: r, version: tag, fileName: name, downloadURL: url, source: .githubRelease,
                                     sourceLabel: "GitHub release · \(o)/\(r)", trust: .official, container: .zip)
                f.files = [c]; f.autoPick = c
                return
            }
            log("\(name) isn't an IPA – checking the release instead…")
            try await searchRepo(o, r, ref: nil, tag: tag, into: &f)

        case let .file(o, r, ref, path, raw):
            let name = (path as NSString).lastPathComponent
            let l = name.lowercased()
            if l.hasSuffix(".ipa") || l.hasSuffix(".zip") {
                log("File in the repo: \(path) → raw download link")
                let c = IPACandidate(name: r, version: ref, fileName: name, downloadURL: raw, source: .repoFile,
                                     sourceLabel: "Repo file · \(o)/\(r)", trust: .official,
                                     pageURL: URL(string: "https://github.com/\(o)/\(r)/blob/\(ref)/\(path)"),
                                     container: l.hasSuffix(".zip") ? .zip : nil)
                f.files = [c]; f.autoPick = c
                return
            }
            log("\(name) isn't an IPA – searching the whole repo…")
            try await searchRepo(o, r, ref: ref, tag: nil, into: &f)

        case let .artifact(o, r, id):
            log("Reading Actions artifact #\(id)…")
            let resp = try await github.get("/repos/\(o.pathEsc)/\(r.pathEsc)/actions/artifacts/\(id)")
            guard resp.ok, let a = try? JSONDecoder().decode(GHArtifact.self, from: resp.data) else {
                f.notes.append("That Actions artifact wasn't found (it may have expired or the repo is private)."); return
            }
            let c = artifactCandidate(a, owner: o, repo: r, pageURL: nil)
            log("Found artifact \(a.name)\(a.size_in_bytes.map { " (\(Self.size($0)))" } ?? "")")
            f.files = [c]
            if a.expired == true { f.notes.append("This artifact has expired – GitHub deletes them after a while. Run the workflow again for a new one.") }
            else if github.token != nil { f.autoPick = c }

        case let .run(o, r, runID):
            log("Reading the artifacts of Actions run #\(runID)…")
            let arts = try await artifacts(o, r, runID: runID)
            f.files = arts.map { artifactCandidate($0, owner: o, repo: r, pageURL: URL(string: "https://github.com/\(o)/\(r)/actions/runs/\(runID)")) }
            log(arts.isEmpty ? "No usable artifacts in that run." : "Found \(arts.count) artifact(s): " + arts.map(\.name).joined(separator: ", "))
            pickArtifact(&f)
            if f.files.isEmpty { f.notes.append("That run has no IPA artifacts (they may have expired).") }

        case let .actions(o, r):
            try await latestArtifacts(o, r, into: &f)
            if f.files.isEmpty { f.notes.append("No recent successful Actions run with an IPA artifact.") }

        case let .release(o, r, tag):
            try await searchRepo(o, r, ref: nil, tag: tag, into: &f)

        case let .releases(o, r), let .repo(o, r, nil):
            try await searchRepo(o, r, ref: nil, tag: nil, into: &f)

        case let .repo(o, r, ref):
            try await searchRepo(o, r, ref: ref, tag: nil, into: &f)
        }
    }

    // MARK: repo search: releases → files → Actions

    func searchRepo(_ o: String, _ r: String, ref: String?, tag: String?, into f: inout IPAFind) async throws {
        log("Opening \(o)/\(r) on GitHub…")
        guard let info = try await github.repo(o, r) else {
            f.repoMissing = true
            f.notes.append("No public GitHub repo at \(o)/\(r) (it may be private, renamed or deleted).")
            log("Repo not found.")
            return
        }
        f.title = info.name
        f.subtitle = [info.owner.login, info.description].compactMap { $0 }.joined(separator: " · ")
        if Blocklist.isSuspicious(info.name + " " + (info.description ?? "")) {
            f.notes.append("\(info.full_name) looks like a cracked or modified copy of someone else's app, so IPA Finder won't download from it.")
            log("Skipped: looks like a modified copy of another app.")
            return
        }

        // 1. release assets
        log(tag.map { "Checking release \($0)…" } ?? "Checking GitHub releases…")
        var releases: [GHRelease] = []
        if let tag, let rel = try await github.release(o, r, tag: tag) { releases.append(rel) }
        let all = try await github.releases(o, r, perPage: 30).filter { $0.draft != true }
        // the release GitHub marks "latest" (newest non-pre-release) first, then the rest newest first
        if tag == nil, let latest = all.first(where: { $0.prerelease != true }) { releases.append(latest) }
        releases += all
        var seenTags = Set<String>()
        releases = releases.filter { seenTags.insert($0.tag_name).inserted }

        var firstWithIPA: [IPACandidate]?
        var firstWithZip: [IPACandidate]?
        for rel in releases {
            let page = rel.html_url.flatMap(URL.init(string:))
            let ver = rel.tag_name + (rel.prerelease == true ? " (pre-release)" : "")
            let date = rel.published_at.map { String($0.prefix(10)) }
            var ipas: [IPACandidate] = [], zips: [IPACandidate] = []
            for a in rel.assets {
                guard let u = URL(string: a.browser_download_url), !Blocklist.isBlocked(url: u) else { continue }
                if Self.isPhoneIPA(a.name) {
                    ipas.append(IPACandidate(name: info.name, version: ver, fileName: a.name, downloadURL: u, sizeBytes: a.size,
                                             source: .githubRelease, sourceLabel: "GitHub release · \(info.full_name)", trust: .official,
                                             pageURL: page, published: date))
                } else if Self.isZipWithIPA(a.name) {
                    zips.append(IPACandidate(name: info.name, version: ver, fileName: a.name, downloadURL: u, sizeBytes: a.size,
                                             source: .githubRelease, sourceLabel: "GitHub release · \(info.full_name)", trust: .official,
                                             pageURL: page, published: date, container: .zip))
                }
            }
            if firstWithIPA == nil, !ipas.isEmpty {
                firstWithIPA = ipas
                log("Found " + ipas.map { "\($0.fileName)\($0.sizeBytes.map { " (\(Self.size($0)))" } ?? "")" }.joined(separator: ", ") + " in \(rel.tag_name)")
            }
            if firstWithZip == nil, !zips.isEmpty {
                firstWithZip = zips
                log("Found zip " + zips.map(\.fileName).joined(separator: ", ") + " in \(rel.tag_name) (may contain an IPA)")
            }
            f.files += ipas + zips
            if f.files.count >= 20 { break }
        }
        if !releases.isEmpty, f.files.isEmpty { log("\(releases.count) release(s), but no IPA files in them.") }
        if releases.isEmpty { log("No releases.") }

        if let ipas = firstWithIPA {
            // put the newest IPAs first, zips after
            f.files.sort { a, b in (a.kind == .ipa ? 0 : 1) < (b.kind == .ipa ? 0 : 1) }
            if ipas.count == 1 { f.autoPick = ipas[0] }
            else if let only = ipas.filter({ $0.fileName.lowercased().contains("ios") || $0.fileName.lowercased().contains("iphone") }).first,
                    ipas.filter({ $0.fileName.lowercased().contains("ios") || $0.fileName.lowercased().contains("iphone") }).count == 1 { f.autoPick = only }
            return
        }
        if let zips = firstWithZip, zips.count == 1 { f.autoPick = zips[0] }
        if !f.files.isEmpty { return }

        // 2. .ipa files committed to the repo
        let branch = ref ?? info.default_branch ?? "main"
        log("Scanning the repo's files for .ipa…")
        if let tree = try await github.tree(o, r, ref: branch) {
            let hits = tree.tree.filter { $0.type == "blob" && (Self.isPhoneIPA($0.path) || $0.path.lowercased().hasSuffix(".ipa.zip")) }
            for e in hits.prefix(10) {
                let enc = e.path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
                guard let u = URL(string: "https://github.com/\(o)/\(r)/raw/\(branch)/\(enc)") else { continue }
                f.files.append(IPACandidate(name: info.name, version: branch, fileName: (e.path as NSString).lastPathComponent, downloadURL: u,
                                            sizeBytes: e.size, source: .repoFile, sourceLabel: "Repo file · \(e.path)", trust: .official,
                                            pageURL: URL(string: "https://github.com/\(o)/\(r)/blob/\(branch)/\(enc)"),
                                            container: e.path.lowercased().hasSuffix(".zip") ? .zip : nil))
            }
            log(hits.isEmpty ? "No .ipa files in the repo." : "Found " + hits.prefix(5).map(\.path).joined(separator: ", "))
            if tree.truncated == true && hits.isEmpty { log("(The repo is very large – only part of it could be listed.)") }
            if f.files.count == 1 { f.autoPick = f.files[0] }
            if !f.files.isEmpty { return }
        }

        // 3. GitHub Actions builds
        try await latestArtifacts(o, r, into: &f)
        if f.files.isEmpty { log("No IPA file found on GitHub for \(info.full_name).") }
    }

    // MARK: Actions artifacts

    func artifacts(_ o: String, _ r: String, runID: Int) async throws -> [GHArtifact] {
        let resp = try await github.get("/repos/\(o.pathEsc)/\(r.pathEsc)/actions/runs/\(runID)/artifacts?per_page=30")
        guard resp.ok, let obj = try? JSONDecoder().decode([String: [GHArtifact]].self, from: Self.onlyKey("artifacts", resp.data)) else { return [] }
        return (obj["artifacts"] ?? []).filter { Self.isUsefulArtifact($0.name) }
    }

    func latestArtifacts(_ o: String, _ r: String, into f: inout IPAFind) async throws {
        log("Checking GitHub Actions builds…")
        let resp = try await github.get("/repos/\(o.pathEsc)/\(r.pathEsc)/actions/runs?status=success&per_page=5")
        guard resp.ok, let obj = try? JSONDecoder().decode([String: [GHActionsRun]].self, from: Self.onlyKey("workflow_runs", resp.data)),
              let runs = obj["workflow_runs"], !runs.isEmpty else { log("No successful Actions runs."); return }
        for run in runs.prefix(3) {
            let arts = try await artifacts(o, r, runID: run.id).filter { $0.expired != true }
            guard !arts.isEmpty else { continue }
            let page = run.html_url.flatMap(URL.init(string:))
            f.files += arts.map { artifactCandidate($0, owner: o, repo: r, pageURL: page) }
            log("Found Actions build \"\(run.display_title ?? run.name ?? "#\(run.id)")\": " + arts.map { "\($0.name)\($0.size_in_bytes.map { " (\(Self.size($0)))" } ?? "")" }.joined(separator: ", "))
            pickArtifact(&f)
            return
        }
        log("Recent Actions runs have no IPA artifacts.")
    }

    func pickArtifact(_ f: inout IPAFind) {
        let live = f.files.filter { $0.kind == .artifact && $0.expired != true }
        guard github.token != nil else { return }
        let preferred = live.filter { Self.preferArtifact($0.name) }
        if preferred.count == 1 { f.autoPick = preferred[0] } else if live.count == 1 { f.autoPick = live[0] }
    }

    func artifactCandidate(_ a: GHArtifact, owner o: String, repo r: String, pageURL: URL?) -> IPACandidate {
        IPACandidate(name: a.name, version: a.workflow_run?.head_branch, fileName: a.name + ".zip",
                     downloadURL: URL(string: "https://api.github.com/repos/\(o)/\(r)/actions/artifacts/\(a.id)/zip")!,
                     sizeBytes: a.size_in_bytes, source: .actionsArtifact, sourceLabel: "Actions build · \(o)/\(r)", trust: .official,
                     pageURL: pageURL, published: a.created_at.map { String($0.prefix(10)) }, container: .artifact, expired: a.expired)
    }

    /// Keeps only one top-level key of a JSON object (so other fields can't break decoding).
    static func onlyKey(_ key: String, _ d: Data) -> Data {
        guard let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let v = obj[key],
              let out = try? JSONSerialization.data(withJSONObject: [key: v]) else { return Data("{}".utf8) }
        return out
    }

    static func size(_ b: Int64) -> String {
        b >= 1_000_000 ? String(format: "%.1f MB", Double(b) / 1_000_000) : "\(max(1, b / 1000)) KB"
    }
}
