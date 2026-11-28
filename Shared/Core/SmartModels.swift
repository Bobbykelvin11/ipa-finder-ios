import Foundation

/// Ready IPA first, then buildable from source, then official App Store only.
public enum HitTier: Int, Codable, Hashable, Sendable, Comparable {
    case readyIPA = 0, buildable = 1, officialStore = 2
    public static func < (a: HitTier, b: HitTier) -> Bool { a.rawValue < b.rawValue }
    public var label: String {
        switch self {
        case .readyIPA: return "Ready IPA"
        case .buildable: return "Can be built"
        case .officialStore: return "App Store only"
        }
    }
}

public enum SearchLane: String, Codable, CaseIterable, Hashable, Sendable {
    case github, altStore, fdroid, appStore
    public var title: String {
        switch self {
        case .github: return "GitHub"
        case .altStore: return "AltStore sources"
        case .fdroid: return "F-Droid"
        case .appStore: return "App Store"
        }
    }
    public var icon: String {
        switch self {
        case .github: return "chevron.left.forwardslash.chevron.right"
        case .altStore: return "shippingbox"
        case .fdroid: return "play.fill"
        case .appStore: return "applelogo"
        }
    }
}

public enum LaneStatus: Hashable, Sendable {
    case waiting, running, done, failed(String)
}

public struct LaneState: Hashable, Sendable {
    public var status: LaneStatus = .waiting
    public var found: Int = 0
    public init() {}
}

/// One ranked answer to "what app do you need?".
public struct SmartHit: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    /// One line: what it is and why it's listed.
    public var summary: String
    public var tier: HitTier
    public var lane: SearchLane
    public var sourceLabel: String
    public var stars: Int?
    public var updated: String?          // yyyy-MM-dd
    public var sizeBytes: Int64?
    public var trust: Trust
    public var candidate: IPACandidate?
    public var build: BuildOption?
    public var storeURL: URL?
    public var repoURL: URL?
    public var iconURL: URL?
    public var relevance: Double
    public var score: Double = 0

    public init(id: String, title: String, summary: String, tier: HitTier, lane: SearchLane, sourceLabel: String,
                stars: Int? = nil, updated: String? = nil, sizeBytes: Int64? = nil, trust: Trust = .official,
                candidate: IPACandidate? = nil, build: BuildOption? = nil, storeURL: URL? = nil, repoURL: URL? = nil,
                iconURL: URL? = nil, relevance: Double = 0.5) {
        self.id = id; self.title = title; self.summary = summary; self.tier = tier; self.lane = lane
        self.sourceLabel = sourceLabel; self.stars = stars; self.updated = updated; self.sizeBytes = sizeBytes
        self.trust = trust; self.candidate = candidate; self.build = build; self.storeURL = storeURL
        self.repoURL = repoURL; self.iconURL = iconURL; self.relevance = relevance
    }
}

/// Everything the UI needs while (and after) a smart search runs.
public struct SmartSnapshot: Sendable {
    public var query: String
    public var plan: QueryPlan?
    public var phase: String = "Understanding your request…"
    public var lanes: [SearchLane: LaneState] = Dictionary(uniqueKeysWithValues: SearchLane.allCases.map { ($0, LaneState()) })
    public var hits: [SmartHit] = []
    public var notes: [String] = []
    public var finished = false
    public var refused = false

    public init(query: String) { self.query = query }

    public var found: Int { hits.count }

    /// "Searching GitHub… AltStore sources… found 6"
    public var progressLine: String {
        if finished { return found == 0 ? "Done – nothing found" : "Done – found \(found)" }
        let running = SearchLane.allCases.filter { lanes[$0]?.status == .running || lanes[$0]?.status == .waiting }
        if plan == nil { return phase }
        let names = running.map { $0.title + "…" }.joined(separator: " ")
        return (names.isEmpty ? "Ranking…" : "Searching " + names) + (found > 0 ? " found \(found)" : "")
    }

    public func hits(in tier: HitTier) -> [SmartHit] { hits.filter { $0.tier == tier } }
}

/// Ranks hits and keeps the list tidy.
public enum SmartRank {
    public static func score(_ h: SmartHit, now: Date) -> Double {
        var s = h.relevance * 100
        switch h.trust { case .official: s += 10; case .curated: s += 8; case .unofficial: s += 0 }
        if let st = h.stars, st > 0 { s += min(log10(Double(st) + 1) * 8, 30) }
        if let u = h.updated, let d = day(u) {
            let age = now.timeIntervalSince(d) / 86_400
            s += age < 180 ? 12 : age < 365 ? 8 : age < 730 ? 3 : -10
        }
        if let t = h.build?.projectType, t.experimental { s -= 20 }
        return s
    }

    static func day(_ s: String) -> Date? {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        return f.date(from: String(s.prefix(10)))
    }

    public static func ranked(_ hits: [SmartHit], now: Date, limit: Int = 14) -> [SmartHit] {
        var scored = hits.map { h -> SmartHit in var x = h; x.score = score(h, now: now); return x }
        scored.sort { a, b in a.tier != b.tier ? a.tier < b.tier : (a.score != b.score ? a.score > b.score : a.title < b.title) }
        // keep the App Store block short – it's only there to name the official app
        var store = 0
        scored = scored.filter { if $0.tier == .officialStore { store += 1; return store <= 3 }; return true }
        return Array(scored.prefix(limit))
    }
}
