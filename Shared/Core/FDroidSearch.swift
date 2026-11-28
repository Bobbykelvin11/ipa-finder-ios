import Foundation

public struct FDroidHit: Hashable, Sendable {
    public var package: String
    public var name: String
    public var summary: String
    public var license: String?
}

public enum FDroidSearchParse {
    /// Reads search.f-droid.org result pages.
    public static func hits(_ html: String) -> [FDroidHit] {
        guard let block = try? NSRegularExpression(pattern: #"<a class="package-header" href="[^"]*?/packages/([^"/]+)/?"[^>]*>(.*?)</a>"#, options: [.dotMatchesLineSeparators]),
              let nameRx = try? NSRegularExpression(pattern: #"package-name">\s*(.*?)\s*</h4>"#, options: [.dotMatchesLineSeparators]),
              let sumRx = try? NSRegularExpression(pattern: #"package-summary">(.*?)</span>"#, options: [.dotMatchesLineSeparators]),
              let licRx = try? NSRegularExpression(pattern: #"package-license">(.*?)</span>"#, options: [.dotMatchesLineSeparators])
        else { return [] }
        let ns = html as NSString
        var out: [FDroidHit] = []
        for m in block.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let pkg = ns.substring(with: m.range(at: 1))
            let inner = ns.substring(with: m.range(at: 2))
            func first(_ rx: NSRegularExpression) -> String? {
                let n = inner as NSString
                guard let r = rx.firstMatch(in: inner, range: NSRange(location: 0, length: n.length)) else { return nil }
                return decode(n.substring(with: r.range(at: 1)))
            }
            guard let name = first(nameRx), !name.isEmpty else { continue }
            out.append(FDroidHit(package: pkg, name: name, summary: first(sumRx) ?? "", license: first(licRx)))
        }
        return out
    }

    static func decode(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        for (a, b) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
