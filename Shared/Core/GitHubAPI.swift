import Foundation

/// Thin GitHub REST wrapper. Works without a token (60 requests/hour) and with the user's token (5,000/hour).
public struct GitHubAPI: Sendable {
    public var http: HTTPClient
    public var token: String?
    public var base = URL(string: "https://api.github.com")!

    public init(http: HTTPClient, token: String? = nil) {
        self.http = http
        self.token = token?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    public func request(_ path: String, method: String = "GET", body: Data? = nil) -> HTTPRequest {
        let url = URL(string: base.absoluteString + path)!
        var h = ["Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28"]
        if let token { h["Authorization"] = "Bearer \(token)" }
        if body != nil { h["Content-Type"] = "application/json" }
        return HTTPRequest(url: url, method: method, headers: h, body: body)
    }

    public func get(_ path: String) async throws -> HTTPResponse {
        let r = try await http.send(request(path))
        if r.status == 403 || r.status == 429, r.headers["x-ratelimit-remaining"] == "0" || r.text.contains("rate limit") {
            throw HTTPError.rateLimited
        }
        return r
    }

    public func repo(_ owner: String, _ repo: String) async throws -> GHRepo? {
        let r = try await get("/repos/\(owner.pathEsc)/\(repo.pathEsc)")
        if r.status == 404 { return nil }
        guard r.ok else { throw HTTPError.status(r.status, message(r)) }
        return try GitHubParse.repo(r.data)
    }

    public func releases(_ owner: String, _ repo: String, perPage: Int = 15) async throws -> [GHRelease] {
        let r = try await get("/repos/\(owner.pathEsc)/\(repo.pathEsc)/releases?per_page=\(perPage)")
        guard r.ok else { return [] }
        return (try? GitHubParse.releases(r.data)) ?? []
    }

    public func release(_ owner: String, _ repo: String, tag: String) async throws -> GHRelease? {
        let r = try await get("/repos/\(owner.pathEsc)/\(repo.pathEsc)/releases/tags/\(tag.pathEsc)")
        guard r.ok else { return nil }
        return try? GitHubParse.release(r.data)
    }

    public func tree(_ owner: String, _ repo: String, ref: String) async throws -> GHTree? {
        let r = try await get("/repos/\(owner.pathEsc)/\(repo.pathEsc)/git/trees/\(ref.pathEsc)?recursive=1")
        guard r.ok else { return nil }
        return try? GitHubParse.tree(r.data)
    }

    public func searchRepos(_ q: String, perPage: Int = 8) async throws -> [GHRepo] {
        let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? q
        let r = try await get("/search/repositories?q=\(enc)&sort=stars&order=desc&per_page=\(perPage)")
        guard r.ok else { return [] }
        return (try? GitHubParse.search(r.data).items) ?? []
    }

    /// raw.githubusercontent.com does not count against the API limit.
    public func raw(_ owner: String, _ repo: String, ref: String, path: String) async throws -> Data? {
        let encPath = path.split(separator: "/").map { String($0).pathEsc }.joined(separator: "/")
        guard let u = URL(string: "https://raw.githubusercontent.com/\(owner.pathEsc)/\(repo.pathEsc)/\(ref.pathEsc)/\(encPath)") else { return nil }
        let r = try await http.send(HTTPRequest(url: u))
        return r.ok ? r.data : nil
    }

    func message(_ r: HTTPResponse) -> String {
        (try? JSONSerialization.jsonObject(with: r.data) as? [String: Any])?["message"] as? String ?? ""
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
    var pathEsc: String { addingPercentEncoding(withAllowedCharacters: .urlPathSegmentAllowed) ?? self }
}

extension CharacterSet {
    static let urlPathSegmentAllowed: CharacterSet = {
        var c = CharacterSet.urlPathAllowed; c.remove(charactersIn: "/?#"); return c
    }()
    static let urlQueryValueAllowed: CharacterSet = {
        var c = CharacterSet.urlQueryAllowed; c.remove(charactersIn: "&+=?#"); return c
    }()
}
