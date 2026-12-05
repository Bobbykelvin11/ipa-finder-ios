import Foundation

// MARK: GitHub

public struct GHRepo: Decodable, Hashable, Sendable {
    public struct Owner: Decodable, Hashable, Sendable { public var login: String; public var avatar_url: String? }
    public struct License: Decodable, Hashable, Sendable { public var spdx_id: String?; public var name: String? }
    public var name: String
    public var full_name: String
    public var html_url: String
    public var description: String?
    public var default_branch: String?
    public var stargazers_count: Int?
    public var fork: Bool?
    public var archived: Bool?
    public var language: String?
    public var license: License?
    public var owner: Owner
    public var homepage: String?
    public var topics: [String]?
    public var pushed_at: String?
}

public struct GHAsset: Decodable, Hashable, Sendable {
    public var name: String
    public var size: Int64?
    public var browser_download_url: String
    public var download_count: Int?
}

public struct GHRelease: Decodable, Hashable, Sendable {
    public var tag_name: String
    public var name: String?
    public var html_url: String?
    public var prerelease: Bool?
    public var draft: Bool?
    public var published_at: String?
    public var assets: [GHAsset]
}

public struct GHSearch: Decodable, Sendable { public var total_count: Int?; public var items: [GHRepo] }

public struct GHTree: Decodable, Sendable {
    public struct Entry: Decodable, Sendable { public var path: String; public var type: String; public var size: Int64? }
    public var tree: [Entry]
    public var truncated: Bool?
}

public enum GitHubParse {
    static let decoder = JSONDecoder()

    public static func repo(_ d: Data) throws -> GHRepo { try decoder.decode(GHRepo.self, from: d) }
    public static func releases(_ d: Data) throws -> [GHRelease] { try decoder.decode([GHRelease].self, from: d) }
    public static func release(_ d: Data) throws -> GHRelease { try decoder.decode(GHRelease.self, from: d) }
    public static func search(_ d: Data) throws -> GHSearch { try decoder.decode(GHSearch.self, from: d) }
    public static func tree(_ d: Data) throws -> GHTree { try decoder.decode(GHTree.self, from: d) }

    /// All .ipa assets of non-draft releases, newest first, one per file name.
    public static func ipaCandidates(from releases: [GHRelease], repo: String, appName: String, trust: Trust,
                                     limit: Int = 6) -> [IPACandidate] {
        var out: [IPACandidate] = []
        var seenNames = Set<String>()
        for r in releases where r.draft != true {
            for a in r.assets where a.name.lowercased().hasSuffix(".ipa") {
                guard let u = URL(string: a.browser_download_url), !Blocklist.isBlocked(url: u) else { continue }
                if Blocklist.isSuspicious(a.name) { continue }
                let lower = a.name.lowercased()
                // iPhone IPAs only (skip visionOS / tvOS / macOS builds)
                if ["visionos", "tvos", "watchos", "macos", "-mac.", "catalyst"].contains(where: { lower.contains($0) }) { continue }
                let key = a.name.lowercased()
                    .replacingOccurrences(of: r.tag_name.lowercased(), with: "")
                    .replacingOccurrences(of: #"[0-9._-]+"#, with: "", options: .regularExpression)
                if seenNames.contains(key) && out.count >= 2 { continue }
                seenNames.insert(key)
                out.append(IPACandidate(
                    name: appName, version: r.tag_name + (r.prerelease == true ? " (pre-release)" : ""),
                    fileName: a.name, downloadURL: u, sizeBytes: a.size, source: .githubRelease,
                    sourceLabel: "GitHub release · \(repo)", trust: trust,
                    pageURL: r.html_url.flatMap(URL.init(string:)), published: r.published_at.map { String($0.prefix(10)) }))
                if out.count >= limit { return out }
            }
        }
        return out
    }
}

// MARK: iTunes

public struct ITunesApp: Decodable, Hashable, Sendable {
    public var trackId: Int?
    public var trackName: String
    public var artistName: String?
    public var sellerName: String?
    public var sellerUrl: String?
    public var bundleId: String?
    public var trackViewUrl: String?
    public var artworkUrl100: String?
    public var artworkUrl512: String?
    public var price: Double?
    public var formattedPrice: String?
    public var primaryGenreName: String?
    public var version: String?
    public var description: String?
    public var fileSizeBytes: String?
    public var currentVersionReleaseDate: String?
    public var userRatingCount: Int?
    public var averageUserRating: Double?
}

public enum ITunesParse {
    struct Envelope: Decodable { var resultCount: Int; var results: [ITunesApp] }
    public static func apps(_ d: Data) throws -> [ITunesApp] {
        try JSONDecoder().decode(Envelope.self, from: d).results
    }
}

// MARK: F-Droid fdroiddata metadata (YAML subset)

public struct FDroidMeta: Hashable, Sendable {
    public var name: String?
    public var sourceCode: URL?
    public var repo: URL?
    public var website: URL?
    public var license: String?
}

public enum FDroidParse {
    /// Reads the few top-level "Key: value" lines we need from metadata/<package>.yml.
    public static func meta(_ text: String) -> FDroidMeta {
        var m = FDroidMeta()
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw)
            guard let c = line.first, !c.isWhitespace, c != "-", let r = line.range(of: ": ") else { continue }
            let key = String(line[..<r.lowerBound])
            var value = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("'") || value.hasPrefix("\"") { value = String(value.dropFirst().dropLast()) }
            switch key {
            case "AutoName", "Name": if m.name == nil || key == "Name" { m.name = value }
            case "SourceCode": m.sourceCode = URL(string: value)
            case "Repo": m.repo = URL(string: value)
            case "WebSite": m.website = URL(string: value)
            case "License": m.license = value
            default: break
            }
        }
        return m
    }

    /// owner/repo from a GitHub URL ("https://github.com/a/b.git").
    public static func githubRepo(_ url: URL?) -> (String, String)? {
        guard let u = url, case let .github(owner, repo, _) = LinkClassifier.classify(u) else { return nil }
        return (owner, repo)
    }
}

// MARK: AltStore / SideStore source JSON

public struct AltSourceApp: Hashable, Sendable {
    public var name: String
    public var bundleID: String?
    public var developer: String?
    public var version: String?
    public var downloadURL: URL
    public var size: Int64?
    public var iconURL: URL?
    public var subtitle: String?
}

public enum AltSourceParse {
    public struct Source: Hashable, Sendable { public var name: String; public var apps: [AltSourceApp] }

    /// Supports the classic (top-level downloadURL) and the v2 (versions[0]) formats.
    public static func source(_ d: Data) -> Source? {
        guard let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let apps = obj["apps"] as? [[String: Any]] else { return nil }
        var out: [AltSourceApp] = []
        for a in apps {
            guard let name = a["name"] as? String else { continue }
            let versions = a["versions"] as? [[String: Any]]
            let v0 = versions?.first
            let dl = (v0?["downloadURL"] as? String) ?? (a["downloadURL"] as? String)
            guard let s = dl, let u = URL(string: s), u.path.lowercased().hasSuffix(".ipa") || s.lowercased().contains(".ipa") else { continue }
            if Blocklist.isBlocked(url: u) || Blocklist.isSuspicious(name) { continue }
            let size = (v0?["size"] as? NSNumber)?.int64Value ?? (a["size"] as? NSNumber)?.int64Value
            out.append(AltSourceApp(
                name: name, bundleID: a["bundleIdentifier"] as? String, developer: a["developerName"] as? String,
                version: (v0?["version"] as? String) ?? (a["version"] as? String), downloadURL: u, size: size,
                iconURL: (a["iconURL"] as? String).flatMap(URL.init(string:)),
                subtitle: (a["subtitle"] as? String) ?? (a["localizedDescription"] as? String).map { String($0.prefix(120)) }))
        }
        return Source(name: obj["name"] as? String ?? "Source", apps: out)
    }
}

// MARK: HTML pages

public struct RepoRef: Codable, Hashable, Sendable {
    public var owner: String
    public var repo: String
    public init(_ owner: String, _ repo: String) { self.owner = owner; self.repo = repo }
    public var fullName: String { "\(owner)/\(repo)" }
    public var url: URL { URL(string: "https://github.com/\(owner)/\(repo)")! }
}

public struct PageInfo: Hashable, Sendable {
    public var title: String?
    public var ipaLinks: [URL] = []
    public var githubRepos: [RepoRef] = []
    public var appStoreIDs: [String] = []
    public var playPackages: [String] = []
    public var altSources: [URL] = []
}

public enum HTMLParse {
    public static func page(_ html: String, base: URL) -> PageInfo {
        var info = PageInfo()
        info.title = metaContent(html, "og:title") ?? metaContent(html, "twitter:title") ?? tagText(html, "title")
        info.title = info.title.map(decodeEntities)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let hrefRe = try! NSRegularExpression(pattern: #"(?i)href\s*=\s*["']([^"'#]+)["']"#)
        let ns = html as NSString
        var seen = Set<String>()
        for m in hrefRe.matches(in: html, range: NSRange(location: 0, length: min(ns.length, 3_000_000))) {
            let raw = decodeEntities(ns.substring(with: m.range(at: 1)))
            guard let u = URL(string: raw, relativeTo: base)?.absoluteURL, seen.insert(u.absoluteString).inserted else { continue }
            if Blocklist.isBlocked(url: u) { continue }
            switch LinkClassifier.classify(u) {
            case .directIPA(let d): if info.ipaLinks.count < 8 { info.ipaLinks.append(d) }
            case let .github(o, r, _):
                if !info.githubRepos.contains(where: { $0.fullName.lowercased() == "\(o)/\(r)".lowercased() }), info.githubRepos.count < 6 {
                    info.githubRepos.append(RepoRef(o, r))
                }
            case .appStore(let id, _): if !info.appStoreIDs.contains(id) { info.appStoreIDs.append(id) }
            case .playStore(let p): if !info.playPackages.contains(p) { info.playPackages.append(p) }
            case .altSource(let s): if !info.altSources.contains(s) { info.altSources.append(s) }
            default: break
            }
        }
        return info
    }

    static func metaContent(_ html: String, _ prop: String) -> String? {
        let p = NSRegularExpression.escapedPattern(for: prop)
        for pat in [#"(?is)<meta[^>]+(?:property|name)\s*=\s*["']"# + p + #"["'][^>]*content\s*=\s*["']([^"']*)["']"#,
                    #"(?is)<meta[^>]+content\s*=\s*["']([^"']*)["'][^>]*(?:property|name)\s*=\s*["']"# + p + #"["']"#] {
            if let v = firstGroup(html, pat), !v.isEmpty { return v }
        }
        return nil
    }

    static func tagText(_ html: String, _ tag: String) -> String? {
        firstGroup(html, "(?is)<\(tag)[^>]*>(.*?)</\(tag)>")
    }

    static func firstGroup(_ s: String, _ pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: min(ns.length, 3_000_000))), m.numberOfRanges > 1,
              m.range(at: 1).location != NSNotFound else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    public static func decodeEntities(_ s: String) -> String {
        var t = s
        for (k, v) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&#8211;", "–"), ("&#8212;", "—")] {
            t = t.replacingOccurrences(of: k, with: v)
        }
        return t
    }
}
