import Foundation

/// The built-in "AI": works offline, needs no key. Cleans a plain-language request, spots a "like <app>"
/// reference, and expands words into synonyms and good search phrases.
public enum KeywordExpander {
    struct Known { var display: String; var queries: [String]; var apps: [String] }

    /// Well-known apps people ask for "something like". Only legit open-source / official alternatives.
    static let known: [String: Known] = [
        "spotify": Known(display: "Spotify", queries: ["music streaming client", "music player"], apps: ["Spotube"]),
        "apple music": Known(display: "Apple Music", queries: ["music player"], apps: ["Spotube"]),
        "youtube music": Known(display: "YouTube Music", queries: ["music player", "youtube client"], apps: ["Spotube"]),
        "youtube": Known(display: "YouTube", queries: ["youtube client", "youtube player", "invidious client", "piped client"], apps: ["Yattee"]),
        "netflix": Known(display: "Netflix", queries: ["jellyfin client", "media player"], apps: ["Swiftfin"]),
        "plex": Known(display: "Plex", queries: ["jellyfin client", "media server client"], apps: ["Swiftfin"]),
        "whatsapp": Known(display: "WhatsApp", queries: ["encrypted messenger", "secure chat"], apps: ["Signal", "Element"]),
        "telegram": Known(display: "Telegram", queries: ["telegram client"], apps: ["Telegram"]),
        "twitter": Known(display: "X (Twitter)", queries: ["mastodon client", "twitter client"], apps: ["Ice Cubes"]),
        "instagram": Known(display: "Instagram", queries: ["pixelfed client", "photo sharing"], apps: ["Pixelfed"]),
        "reddit": Known(display: "Reddit", queries: ["reddit client", "lemmy client"], apps: []),
        "minecraft": Known(display: "Minecraft", queries: ["minecraft launcher"], apps: ["Amethyst", "PojavLauncher"]),
        "vlc": Known(display: "VLC", queries: ["video player", "media player"], apps: ["VLC"]),
        "bitwarden": Known(display: "Bitwarden", queries: ["password manager"], apps: ["Bitwarden"]),
        "lastpass": Known(display: "LastPass", queries: ["password manager"], apps: ["Bitwarden"]),
        "1password": Known(display: "1Password", queries: ["password manager"], apps: ["Bitwarden"]),
        "google maps": Known(display: "Google Maps", queries: ["maps navigation", "openstreetmap"], apps: ["Organic Maps"]),
        "evernote": Known(display: "Evernote", queries: ["notes app", "markdown notes"], apps: ["Joplin"]),
        "notion": Known(display: "Notion", queries: ["notes app", "markdown notes"], apps: ["Joplin"]),
        "photoshop": Known(display: "Photoshop", queries: ["photo editor", "image editor"], apps: []),
        "capcut": Known(display: "CapCut", queries: ["video editor", "video editing"], apps: []),
        "imovie": Known(display: "iMovie", queries: ["video editor", "video editing"], apps: []),
        "nintendo": Known(display: "Nintendo games", queries: ["game emulator", "retro emulator"], apps: ["Delta", "Provenance"]),
        "playstation": Known(display: "PlayStation games", queries: ["game emulator", "retro emulator"], apps: ["Provenance", "Flycast"]),
        "gameboy": Known(display: "Game Boy", queries: ["game emulator", "retro emulator"], apps: ["Delta", "Provenance"]),
    ]

    /// Words that mean (nearly) the same thing, used to widen searches.
    static let synonymGroups: [[String]] = [
        ["video", "movie", "film", "clip"], ["editor", "editing", "edit", "cutter"], ["music", "audio", "song", "songs"],
        ["player", "playback"], ["photo", "picture", "image", "pic"], ["pdf", "document", "documents"],
        ["reader", "viewer"], ["book", "books", "ebook", "epub"], ["comic", "comics", "manga"], ["browser", "web"],
        ["notes", "note", "notebook", "markdown"], ["todo", "task", "tasks", "reminder", "checklist"],
        ["chat", "messenger", "messaging"], ["vpn", "proxy", "tunnel"], ["emulator", "emulation", "retro"],
        ["game", "games", "gaming"], ["recorder", "recording", "record"], ["file", "files"], ["manager", "explorer"],
        ["weather", "forecast"], ["podcast", "podcasts"], ["downloader", "download manager"], ["calendar", "agenda"],
        ["translate", "translator", "translation"], ["scanner", "scan", "ocr"], ["fitness", "workout", "exercise", "gym"],
        ["finance", "budget", "expense", "money"], ["drawing", "paint", "sketch"], ["maps", "map", "navigation"],
        ["news", "rss", "feed"], ["wallpaper", "wallpapers"], ["keyboard", "typing"], ["launcher", "home screen"],
    ]

    static let stopWords: Set<String> = [
        "a", "an", "the", "and", "or", "for", "to", "of", "in", "on", "with", "without", "that", "which", "who", "my", "me", "i",
        "need", "want", "looking", "look", "find", "get", "give", "show", "please", "some", "any", "good", "best", "great", "nice",
        "cool", "new", "free", "app", "apps", "application", "applications", "ios", "iphone", "ipad", "ipa", "download",
        "something", "like", "similar", "alternative", "alternatives", "instead", "can", "could", "would", "should", "is", "are",
        "be", "it", "its", "do", "does", "simple", "easy", "open", "source", "opensource", "no", "not", "ads", "ad", "adfree",
        "clone", "version", "tool", "tools", "software", "program", "thing", "one", "your", "just", "only", "really", "very",
        "kind", "type", "that", "works", "working", "use", "using", "make", "makes", "from", "by", "at", "as", "so", "ones",
    ]

    static let adFreePattern = #"\b(ad[- ]?free|no[- ]ads?|without ads?|ads?[- ]free|adblock(er)?|ad[- ]blocking|block(s|ing)? ads?)\b"#
    static let referencePatterns = [
        #"\b([a-z0-9+]+)[- ]like\b"#,
        #"\blike ([a-z0-9+]+)"#,
        #"\b(?:alternative|alternatives|replacement|substitute|clone) (?:to|for|of) ([a-z0-9+]+)"#,
        #"\bsimilar to ([a-z0-9+]+)"#,
    ]

    public static func plan(for text: String) -> QueryPlan {
        var s = " " + text.lowercased().replacingOccurrences(of: "’", with: "'") + " "
        s = s.replacingOccurrences(of: "\u{2014}", with: " ").replacingOccurrences(of: "\u{2013}", with: " ")

        // ad-free
        let adFree = s.range(of: adFreePattern, options: .regularExpression) != nil
        s = s.replacingOccurrences(of: adFreePattern, with: " ", options: .regularExpression)

        // known apps mentioned anywhere (longest name first so "youtube music" beats "youtube")
        var refs: [Known] = []
        for key in known.keys.sorted(by: { $0.count > $1.count }) {
            if s.range(of: "\\b\(NSRegularExpression.escapedPattern(for: key))\\b", options: .regularExpression) != nil,
               !refs.contains(where: { $0.display == known[key]!.display }) {
                refs.append(known[key]!)
                s = s.replacingOccurrences(of: "\\b\(NSRegularExpression.escapedPattern(for: key))\\b", with: " ", options: .regularExpression)
            }
        }

        // "X-like", "like X", "alternative to X" for apps we don't know (one word, not an everyday word)
        var unknownRef: String?
        if refs.isEmpty {
            for p in referencePatterns {
                guard let m = s.range(of: p, options: .regularExpression) else { continue }
                let matched = String(s[m])
                let words = matched.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "+" }).map(String.init)
                guard let cand = words.last(where: { $0 != "like" && $0 != "to" && $0 != "for" && $0 != "of" }) ?? words.first,
                      cand.count >= 3, !stopWords.contains(cand), !synonymGroups.contains(where: { $0.contains(cand) }) else { continue }
                unknownRef = cand
                s = s.replacingOccurrences(of: matched, with: " ")
                break
            }
        }

        let tokens = s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            .filter { !stopWords.contains($0) && $0.count >= 2 }
        var seenTok = Set<String>()
        let sig = tokens.filter { seenTok.insert($0).inserted }

        func group(of w: String) -> [String] {
            synonymGroups.first(where: { $0.contains(w) }) ?? [w]
        }

        var queries: [String] = []
        let base = sig.prefix(4).joined(separator: " ")
        let hasRef = !refs.isEmpty || unknownRef != nil
        // "something like Spotify" + one generic word ("music"): the app's own searches are better than the bare word
        if !base.isEmpty, !(hasRef && sig.count <= 1) { queries.append(base) }
        for r in refs { queries += r.queries }
        if let u = unknownRef {
            queries.append("\(u) client")
            if !base.isEmpty { queries.append("\(u) \(base)") }
        }
        // synonym variants: swap one word at a time
        var variants: [String] = []
        for (i, w) in sig.prefix(4).enumerated() where !(hasRef && sig.count <= 1) {
            for syn in group(of: w).prefix(3) where syn != w {
                var t = Array(sig.prefix(4)); t[i] = syn
                variants.append(t.joined(separator: " "))
            }
        }
        queries += variants.prefix(2)
        if sig.count == 1, !hasRef, let g = synonymGroups.first(where: { $0.contains(sig[0]) }), g.count > 1 { queries.append(g[0] == sig[0] ? g[1] : g[0]) }

        var seen = Set<String>()
        queries = queries.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count >= 2 && !Blocklist.isSuspicious($0) && seen.insert($0).inserted }
        queries = Array(queries.prefix(6))

        var apps: [String] = []
        for r in refs { apps += r.apps }
        // a single unknown word is probably an app name ("yattee", "delta")
        if sig.count == 1, refs.isEmpty, synonymGroups.first(where: { $0.contains(sig[0]) }) == nil { apps.append(sig[0].capitalized) }
        if let u = unknownRef, refs.isEmpty { apps.append(u.capitalized) }
        var seenA = Set<String>()
        apps = apps.filter { seenA.insert($0.lowercased()).inserted }

        var groups = sig.prefix(4).map { Array(Set(group(of: $0))) }
        if groups.isEmpty {
            let words = Set(refs.flatMap { $0.queries }.flatMap { $0.split(separator: " ").map(String.init) })
            if !words.isEmpty { groups = [Array(words)] }
        }

        let refName = refs.first?.display ?? unknownRef?.capitalized
        var intent = sig.isEmpty ? "Something like \(refName ?? "that")" : sig.joined(separator: " ")
        if let r = refName, !sig.isEmpty { intent += " (like \(r))" }
        if adFree { intent += ", ad-free" }
        return QueryPlan(intent: intent, queries: queries, apps: apps, reference: refName, groups: groups, adFree: adFree,
                         engine: "Built-in keywords")
    }
}
