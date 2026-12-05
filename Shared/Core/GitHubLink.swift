import Foundation

/// Every kind of GitHub link that can lead to an IPA.
public enum GitHubLink: Equatable, Sendable {
    case repo(owner: String, repo: String, ref: String?)                 // github.com/o/r, /tree/<ref>
    case releases(owner: String, repo: String)                           // /releases, /releases/latest
    case release(owner: String, repo: String, tag: String)               // /releases/tag/<tag>
    case asset(owner: String, repo: String, tag: String, file: String, url: URL)   // /releases/download/<tag>/<file>
    case file(owner: String, repo: String, ref: String, path: String, raw: URL)    // /blob/…, /raw/…, raw.githubusercontent.com
    case actions(owner: String, repo: String)                            // /actions, /actions/workflows/x.yml
    case run(owner: String, repo: String, runID: Int)                    // /actions/runs/<id>(/job/…)
    case artifact(owner: String, repo: String, artifactID: Int)          // /actions/runs/<id>/artifacts/<id>, api …/artifacts/<id>/zip

    public var owner: String {
        switch self {
        case .repo(let o, _, _), .releases(let o, _), .release(let o, _, _), .asset(let o, _, _, _, _), .file(let o, _, _, _, _),
             .actions(let o, _), .run(let o, _, _), .artifact(let o, _, _): return o
        }
    }
    public var repo: String {
        switch self {
        case .repo(_, let r, _), .releases(_, let r), .release(_, let r, _), .asset(_, let r, _, _, _), .file(_, let r, _, _, _),
             .actions(_, let r), .run(_, let r, _), .artifact(_, let r, _): return r
        }
    }

    static let reserved: Set<String> = [
        "orgs", "settings", "topics", "search", "marketplace", "apps", "features", "sponsors", "login", "join", "explore",
        "collections", "trending", "about", "pricing", "enterprise", "notifications", "new", "codespaces", "issues", "pulls",
        "site", "security", "customer-stories", "readme", "events", "users",
    ]

    /// nil when it isn't a GitHub link we understand.
    public static func parse(_ url: URL) -> GitHubLink? {
        let host = (url.host ?? "").lowercased().replacingOccurrences(of: "www.", with: "")
        let c = url.path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }

        if host == "raw.githubusercontent.com", c.count >= 4 {
            // raw.githubusercontent.com/o/r/<ref>/<path>  (also /o/r/refs/heads/<branch>/<path>)
            var ref = c[2], rest = Array(c[3...])
            if ref == "refs", rest.count >= 3, ["heads", "tags"].contains(rest[0]) { ref = rest[1]; rest = Array(rest[2...]) }
            return .file(owner: c[0], repo: c[1], ref: ref, path: rest.joined(separator: "/"), raw: url)
        }
        if host == "api.github.com", c.count >= 6, c[0] == "repos", c[3] == "actions", c[4] == "artifacts", let id = Int(c[5]) {
            return .artifact(owner: c[1], repo: c[2], artifactID: id)
        }
        guard host == "github.com" || host == "m.github.com", c.count >= 2, !reserved.contains(c[0].lowercased()) else { return nil }
        let o = c[0]
        var r = c[1]
        if r.lowercased().hasSuffix(".git") { r = String(r.dropLast(4)) }
        guard c.count >= 3 else { return .repo(owner: o, repo: r, ref: nil) }

        switch c[2] {
        case "releases":
            if c.count >= 6, c[3] == "download" {
                // asset names never contain "/", tags can ("builds/813")
                return .asset(owner: o, repo: r, tag: c[4..<(c.count - 1)].joined(separator: "/"), file: c[c.count - 1], url: url)
            }
            if c.count >= 5, c[3] == "tag" { return .release(owner: o, repo: r, tag: c[4...].joined(separator: "/")) }
            return .releases(owner: o, repo: r)
        case "blob", "raw":
            guard c.count >= 5 else { return .repo(owner: o, repo: r, ref: c.count > 3 ? c[3] : nil) }
            let ref = c[3], path = c[4...].joined(separator: "/")
            let enc = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
            // github.com/o/r/raw/<ref>/<path> works for normal and Git LFS files
            let raw = URL(string: "https://github.com/\(o)/\(r)/raw/\(ref)/\(enc)") ?? url
            return .file(owner: o, repo: r, ref: ref, path: path, raw: raw)
        case "tree":
            return .repo(owner: o, repo: r, ref: c.count > 3 ? c[3] : nil)
        case "actions":
            if c.count >= 5, c[3] == "runs", let run = Int(c[4]) {
                if c.count >= 7, c[5] == "artifacts", let a = Int(c[6]) { return .artifact(owner: o, repo: r, artifactID: a) }
                return .run(owner: o, repo: r, runID: run)
            }
            return .actions(owner: o, repo: r)
        case "suites":
            // github.com/o/r/suites/<suite>/artifacts/<id>
            if let i = c.firstIndex(of: "artifacts"), i + 1 < c.count, let a = Int(c[i + 1]) { return .artifact(owner: o, repo: r, artifactID: a) }
            return .actions(owner: o, repo: r)
        default:
            return .repo(owner: o, repo: r, ref: nil)
        }
    }
}
