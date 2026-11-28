import Foundation
@testable import IPAFinderCore

/// Answers requests from a table of URL prefixes; anything unknown is a 404.
final class MockHTTP: HTTPClient, @unchecked Sendable {
    var routes: [(String, HTTPResponse)] = []
    var requests: [HTTPRequest] = []
    let lock = NSLock()

    func on(_ prefix: String, _ status: Int = 200, _ body: String, headers: [String: String] = [:]) {
        routes.append((prefix, HTTPResponse(status: status, data: Data(body.utf8), headers: headers)))
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        record(request)
        let s = request.url.absoluteString
        // longest matching prefix wins
        // (later routes override earlier ones with the same prefix)
        if let hit = routes.reversed().filter({ s.hasPrefix($0.0) }).max(by: { $0.0.count < $1.0.count }) { return hit.1 }
        return HTTPResponse(status: 404, data: Data("{\"message\":\"Not Found\"}".utf8))
    }

    private func record(_ r: HTTPRequest) { lock.lock(); requests.append(r); lock.unlock() }

    func requested(_ prefix: String) -> Bool { requests.contains { $0.url.absoluteString.hasPrefix(prefix) } }
}

func fixture(_ name: String) -> String {
    let url = Bundle.module.url(forResource: "Fixtures/" + name, withExtension: nil)!
    return try! String(contentsOf: url, encoding: .utf8)
}

func repoJSON(_ owner: String, _ name: String, branch: String = "main", desc: String = "An app", license: Bool = true, language: String = "Swift") -> String {
    """
    {"name":"\(name)","full_name":"\(owner)/\(name)","html_url":"https://github.com/\(owner)/\(name)","description":"\(desc)",
     "default_branch":"\(branch)","stargazers_count":42,"fork":false,"archived":false,"language":"\(language)",
     "license":\(license ? "{\"spdx_id\":\"MIT\",\"name\":\"MIT License\"}" : "null"),
     "owner":{"login":"\(owner)","avatar_url":"https://avatars.githubusercontent.com/u/1"}}
    """
}

func treeJSON(_ paths: [String], truncated: Bool = false) -> String {
    let items = paths.map { "{\"path\":\"\($0)\",\"type\":\"blob\"}" }.joined(separator: ",")
    return "{\"tree\":[\(items)],\"truncated\":\(truncated)}"
}

func releasesJSON(_ assets: [String], tag: String = "v1.0") -> String {
    let a = assets.map { "{\"name\":\"\($0)\",\"size\":1048576,\"browser_download_url\":\"https://github.com/o/r/releases/download/\(tag)/\($0)\"}" }.joined(separator: ",")
    return "[{\"tag_name\":\"\(tag)\",\"name\":\"\(tag)\",\"html_url\":\"https://github.com/o/r/releases/tag/\(tag)\",\"prerelease\":false,\"draft\":false,\"published_at\":\"2026-10-01T10:00:00Z\",\"assets\":[\(a)]}]"
}
