import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct HTTPRequest: Sendable {
    public var url: URL
    public var method: String = "GET"
    public var headers: [String: String] = [:]
    public var body: Data?
    public init(url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil) {
        self.url = url; self.method = method; self.headers = headers; self.body = body
    }
}

public struct HTTPResponse: Sendable {
    public var status: Int
    public var data: Data
    public var headers: [String: String]
    public init(status: Int, data: Data, headers: [String: String] = [:]) { self.status = status; self.data = data; self.headers = headers }
    public var ok: Bool { (200..<300).contains(status) }
    public var text: String { String(decoding: data, as: UTF8.self) }
}

public protocol HTTPClient: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

public enum HTTPError: Error, LocalizedError {
    case status(Int, String)
    case rateLimited
    case badData(String)
    public var errorDescription: String? {
        switch self {
        case let .status(c, m): return "HTTP \(c)\(m.isEmpty ? "" : ": " + m)"
        case .rateLimited: return "GitHub's free hourly limit was reached. Add your GitHub token in Settings to get 5,000 lookups an hour, or try again later."
        case .badData(let m): return m
        }
    }
}

public final class URLSessionHTTPClient: HTTPClient, @unchecked Sendable {
    let session: URLSession
    public init(timeout: TimeInterval = 25) {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout * 2
        cfg.httpAdditionalHeaders = ["User-Agent": "IPAFinder/1.0 (iOS; +https://github.com/Bobbykelvin11/ipa-finder-ios)"]
        session = URLSession(configuration: cfg)
    }
    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var r = URLRequest(url: request.url)
        r.httpMethod = request.method
        r.httpBody = request.body
        for (k, v) in request.headers { r.setValue(v, forHTTPHeaderField: k) }
        return try await withCheckedThrowingContinuation { cont in
            session.dataTask(with: r) { data, resp, err in
                if let err { cont.resume(throwing: err); return }
                let http = resp as? HTTPURLResponse
                var h: [String: String] = [:]
                for (k, v) in http?.allHeaderFields ?? [:] { h[String(describing: k).lowercased()] = String(describing: v) }
                cont.resume(returning: HTTPResponse(status: http?.statusCode ?? 0, data: data ?? Data(), headers: h))
            }.resume()
        }
    }
}
