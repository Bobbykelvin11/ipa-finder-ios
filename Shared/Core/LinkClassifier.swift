import Foundation

public enum LinkClassifier {
    private static let githubReserved: Set<String> = [
        "orgs", "settings", "topics", "search", "marketplace", "apps", "features", "sponsors", "login", "join",
        "explore", "collections", "trending", "about", "pricing", "enterprise", "notifications", "new", "codespaces",
        "issues", "pulls", "site", "security", "customer-stories", "readme", "events", "users",
    ]

    /// Finds the first link in shared text ("Check out this app: https://..."). Accepts bare "github.com/x/y" too.
    public static func firstURL(in text: String) -> URL? {
        let pattern = #"(?i)\b((?:https?|altstore|sidestore|itms-apps|itms|market)://[^\s<>"'\x{201C}\x{201D}]+|(?:www\.)?(?:github\.com|apps\.apple\.com|play\.google\.com|f-droid\.org)/[^\s<>"']+)"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var s = ns.substring(with: m.range(at: 1))
        while let last = s.last, ".,;:!?)]}>".contains(last) { s.removeLast() }
        if !s.contains("://") { s = "https://" + s }
        return URL(string: s) ?? URL(string: s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
    }

    /// Classifies free text: a link if there is one, otherwise an app-name search.
    public static func classify(text: String) -> LinkKind? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let u = firstURL(in: trimmed) { return classify(u) }
        // a bare domain like "example.com/app"
        if !trimmed.contains(" "), trimmed.contains("."), let u = URL(string: "https://" + trimmed), u.host?.contains(".") == true,
           trimmed.range(of: #"^[A-Za-z0-9.-]+\.[A-Za-z]{2,}(/\S*)?$"#, options: .regularExpression) != nil {
            return classify(u)
        }
        return .search(String(trimmed.prefix(80)))
    }

    public static func classify(_ url: URL) -> LinkKind {
        let scheme = url.scheme?.lowercased() ?? ""
        let host = (url.host ?? "").lowercased().replacingOccurrences(of: "www.", with: "")
        let comps = url.path.split(separator: "/").map(String.init)
        let query = queryItems(url)

        if Blocklist.isBlocked(host: host) { return .blocked(host: host) }

        switch scheme {
        case "altstore", "sidestore":
            if let s = query["url"], let u = URL(string: s) {
                if url.host == "install" { return .directIPA(u) }
                return .altSource(u)
            }
        case "itms-apps", "itms":
            if let id = appStoreID(comps, query) { return .appStore(id: id, country: country(comps)) }
        case "market":
            if let id = query["id"] { return .playStore(package: id) }
        default: break
        }

        if host == "github.com" || host == "m.github.com" {
            if comps.count >= 2, !githubReserved.contains(comps[0].lowercased()) {
                let owner = comps[0]
                var repo = comps[1]
                if repo.lowercased().hasSuffix(".git") { repo = String(repo.dropLast(4)) }
                if comps.count >= 3, comps[2] == "releases" {
                    if comps.count >= 6, comps[3] == "download", comps.last!.lowercased().hasSuffix(".ipa") {
                        return .directIPA(url)
                    }
                    if comps.count >= 5, comps[3] == "tag" {
                        return .github(owner: owner, repo: repo, tag: comps[4...].joined(separator: "/"))
                    }
                }
                return .github(owner: owner, repo: repo, tag: nil)
            }
            if comps.count == 1, !githubReserved.contains(comps[0].lowercased()) {
                return .search(comps[0])
            }
        }
        if host == "apps.apple.com" || host == "itunes.apple.com" || host == "apple.co" {
            if let id = appStoreID(comps, query) { return .appStore(id: id, country: country(comps)) }
        }
        if host == "play.google.com" || host == "market.android.com" {
            if let id = query["id"] { return .playStore(package: id) }
        }
        if host == "f-droid.org" || host == "apt.izzysoft.de" {
            if let i = comps.firstIndex(of: "packages"), i + 1 < comps.count { return .fdroid(package: comps[i + 1]) }
        }
        if url.path.lowercased().hasSuffix(".ipa") { return .directIPA(url) }
        if scheme == "http" || scheme == "https" { return .web(url) }
        return .search(url.absoluteString)
    }

    static func queryItems(_ url: URL) -> [String: String] {
        var out: [String: String] = [:]
        for q in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            if let v = q.value { out[q.name] = v }
        }
        return out
    }

    static func appStoreID(_ comps: [String], _ query: [String: String]) -> String? {
        for c in comps.reversed() {
            if c.lowercased().hasPrefix("id"), c.count > 2, c.dropFirst(2).allSatisfy(\.isNumber) { return String(c.dropFirst(2)) }
        }
        if let id = query["id"], id.allSatisfy(\.isNumber) { return id }
        return nil
    }

    static func country(_ comps: [String]) -> String {
        if let f = comps.first, f.count == 2, f.allSatisfy(\.isLetter) { return f.lowercased() }
        return "us"
    }

    /// "Spotify: Music and Podcasts" -> "Spotify". Used to search other places by name.
    public static func searchTerm(fromTitle title: String) -> String {
        var t = title
        for sep in [" - Apps on Google Play", " on the App Store", " – Apps on Google Play", " | ", " – ", " — ", " - ", ": ", " · "] {
            if let r = t.range(of: sep) { t = String(t[..<r.lowerBound]) }
        }
        t = t.replacingOccurrences(of: #"\s*\(.*?\)"#, with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Lower-case alphanumerics only, for fuzzy name comparison.
    public static func normalize(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    public static func namesMatch(_ a: String, _ b: String) -> Bool {
        let x = normalize(a), y = normalize(b)
        guard x.count >= 3, y.count >= 3 else { return !x.isEmpty && x == y }
        return x == y || (x.count >= 4 && y.hasPrefix(x)) || (y.count >= 4 && x.hasPrefix(y))
    }
}
