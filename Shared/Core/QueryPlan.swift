import Foundation

/// What the AI (or the built-in keyword engine) understood from a plain-language request.
public struct QueryPlan: Codable, Hashable, Sendable {
    public var intent: String
    /// Short keyword searches (1–4 words) for GitHub, F-Droid and the App Store.
    public var queries: [String]
    /// Names of real apps / open-source projects that fit the need.
    public var apps: [String]
    /// The well-known app the user wants "something like" (e.g. "Spotify"), if any.
    public var reference: String?
    /// Groups of words that mean the same thing: [["video","movie"],["editor","editing"]].
    public var groups: [[String]]
    public var adFree: Bool
    /// "Apple on-device AI", "Groq", or "Built-in keywords".
    public var engine: String

    public init(intent: String = "", queries: [String] = [], apps: [String] = [], reference: String? = nil,
                groups: [[String]] = [], adFree: Bool = false, engine: String = "Built-in keywords") {
        self.intent = intent; self.queries = queries; self.apps = apps; self.reference = reference
        self.groups = groups; self.adFree = adFree; self.engine = engine
    }

    /// Words from every query, lower-cased.
    public var allWords: Set<String> {
        Set((queries + apps).flatMap { $0.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) })
    }

    // MARK: parsing the model's JSON answer

    /// Pulls the first {...} object out of a model answer (models like to wrap JSON in prose or ``` fences).
    public static func jsonObject(in text: String) -> [String: Any]? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        let slice = String(text[start...end])
        return (try? JSONSerialization.jsonObject(with: Data(slice.utf8))) as? [String: Any]
    }

    /// Cleans a list of model-written strings: trims, caps length, drops piracy words and duplicates.
    static func clean(_ raw: Any?, max: Int, maxLength: Int = 60) -> [String] {
        let arr: [String]
        if let a = raw as? [String] { arr = a }
        else if let s = raw as? String { arr = s.split(separator: ",").map(String.init) }
        else { arr = [] }
        var seen = Set<String>(), out: [String] = []
        for item in arr {
            let t = item.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'`")))
            guard t.count >= 2, t.count <= maxLength, !Blocklist.isSuspicious(t), !Blocklist.isBlocked(host: t),
                  seen.insert(t.lowercased()).inserted else { continue }
            out.append(t)
            if out.count >= max { break }
        }
        return out
    }

    public static func parse(_ text: String, engine: String) throws -> QueryPlan {
        guard let obj = jsonObject(in: text) else { throw SmartError.badAnswer }
        let queries = clean(obj["queries"], max: 5)
        let apps = clean(obj["apps"], max: 6, maxLength: 40)
        guard !queries.isEmpty || !apps.isEmpty else { throw SmartError.badAnswer }
        let ref = clean(obj["reference"], max: 1, maxLength: 40).first
        return QueryPlan(intent: String(((obj["intent"] as? String) ?? "").prefix(140)), queries: queries, apps: apps,
                         reference: ref, groups: [], adFree: (obj["ad_free"] as? Bool) ?? false, engine: engine)
    }

    /// Combines an AI plan with the built-in one: AI queries first, built-in ones fill the gaps.
    public func merged(with builtIn: QueryPlan) -> QueryPlan {
        func union(_ a: [String], _ b: [String], _ n: Int) -> [String] {
            var seen = Set<String>(), out: [String] = []
            for s in a + b where seen.insert(s.lowercased()).inserted { out.append(s); if out.count >= n { break } }
            return out
        }
        return QueryPlan(intent: intent.isEmpty ? builtIn.intent : intent,
                         queries: union(queries, builtIn.queries, 6), apps: union(apps, builtIn.apps, 6),
                         reference: reference ?? builtIn.reference, groups: builtIn.groups,
                         adFree: adFree || builtIn.adFree, engine: engine)
    }

    /// The instructions every AI engine gets.
    public static let instructions = """
    You turn a person's plain-language request for an iPhone app into search terms. Reply with ONE JSON object and nothing else:
    {"intent": "<one short sentence>", "queries": ["<3 to 5 searches of 1-4 words each>"], "apps": ["<up to 6 real app or open-source project names that fit>"], "reference": "<the well-known app they want something like, or empty>", "ad_free": <true|false>}
    Rules: queries must be plain English keywords that would appear in a GitHub repo name or description (no words like free, ios, app, download). Prefer open-source or official apps. Never suggest cracked, modded, tweaked, hacked, unlocked or pirated apps, and never suggest piracy sites. If the request is about getting paid apps for free, return {"intent": "refused", "queries": [], "apps": []}.
    """
}

public enum SmartError: Error, LocalizedError {
    case badAnswer, noKey, invalidKey, timeout, unavailable
    public var errorDescription: String? {
        switch self {
        case .badAnswer: return "The AI answer wasn't readable."
        case .noKey: return "No Groq key saved."
        case .invalidKey: return "Groq rejected that key (check it at console.groq.com/keys)."
        case .timeout: return "The AI took too long."
        case .unavailable: return "This AI engine isn't available."
        }
    }
}

/// An engine that can understand a request. Apple's on-device model and Groq both conform.
public protocol QueryPlanner: Sendable {
    var name: String { get }
    func plan(for text: String) async throws -> QueryPlan
}

// MARK: Groq (optional, free key)

public struct GroqPlanner: QueryPlanner {
    public var http: HTTPClient
    public var apiKey: String
    public var models: [String]
    public var name: String { "Groq" }
    public static let endpoint = URL(string: "https://api.groq.com/openai/v1/chat/completions")!

    public init(http: HTTPClient, apiKey: String, models: [String] = ["llama-3.3-70b-versatile", "llama-3.1-8b-instant"]) {
        self.http = http; self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines); self.models = models
    }

    func body(model: String, text: String) -> Data {
        let obj: [String: Any] = [
            "model": model, "temperature": 0.2, "max_tokens": 400,
            "response_format": ["type": "json_object"],
            "messages": [["role": "system", "content": QueryPlan.instructions],
                         ["role": "user", "content": String(text.prefix(300))]],
        ]
        return (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
    }

    public func plan(for text: String) async throws -> QueryPlan {
        guard !apiKey.isEmpty else { throw SmartError.noKey }
        var lastError: Error = SmartError.badAnswer
        for model in models {
            let req = HTTPRequest(url: Self.endpoint, method: "POST",
                                  headers: ["Authorization": "Bearer \(apiKey)", "Content-Type": "application/json"],
                                  body: body(model: model, text: text))
            let resp = try await http.send(req)
            if resp.status == 401 || resp.status == 403 { throw SmartError.invalidKey }
            guard resp.ok else { lastError = HTTPError.status(resp.status, ""); continue }   // e.g. model limit → try the smaller model
            guard let obj = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any],
                  let choice = (obj["choices"] as? [[String: Any]])?.first,
                  let content = (choice["message"] as? [String: Any])?["content"] as? String else { lastError = SmartError.badAnswer; continue }
            do { return try QueryPlan.parse(content, engine: "Groq") } catch { lastError = error }
        }
        throw lastError
    }

    /// For the Settings "Test key" button.
    public func test() async -> Result<Void, Error> {
        do { _ = try await plan(for: "free video editor"); return .success(()) } catch { return .failure(error) }
    }
}

/// Runs `work` and gives up after `seconds`.
public func withTimeout<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { g in
        g.addTask { try await work() }
        g.addTask { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); throw SmartError.timeout }
        defer { g.cancelAll() }
        return try await g.next()!
    }
}
