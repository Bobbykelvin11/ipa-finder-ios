import Foundation

/// Turns any link (or app name) into downloadable IPAs and/or a "Build IPA" option.
public final class Resolver: @unchecked Sendable {
    public let http: HTTPClient
    public let github: GitHubAPI
    public var sources: [AltSourceRef]
    /// Status lines for the UI ("Checking GitHub releases…").
    public var onStep: (@Sendable (String) -> Void)?

    private let sourceCache = SourceCache()

    public init(http: HTTPClient, githubToken: String? = nil, sources: [AltSourceRef] = AltSources.defaults) {
        self.http = http
        self.github = GitHubAPI(http: http, token: githubToken)
        self.sources = sources
    }

    func step(_ s: String) { onStep?(s) }

    /// The curated AltStore / SideStore sources, fetched in parallel and cached for 30 minutes.
    func loadSources() async -> [(String, [AltSourceApp])] { await sourceCache.load(sources, http: http) }

    public static let encryptedNote = "App Store apps are encrypted with Apple's FairPlay DRM and locked to the buyer's Apple ID, so they can't be downloaded or converted into an IPA. IPA Finder only offers copies the developer published themselves, or open-source builds."
    public static let androidNote = "Android apps (APK/AAB) can't be converted into an iPhone app – an IPA has to be built from iOS source code. If the app is open source and made with Flutter or React Native, IPA Finder can build it; otherwise it looks for an iOS version or an open-source alternative."

    // MARK: entry point

    public func resolve(_ text: String) async -> ResolveResult {
        guard let kind = LinkClassifier.classify(text: text) else {
            return ResolveResult(input: text, kind: .search(""), title: "Nothing to look up", notes: ["Paste a link or type an app name."])
        }
        var result: ResolveResult
        do {
            result = try await resolve(kind: kind, input: text)
        } catch {
            result = ResolveResult(input: text, kind: kind, title: "Couldn't finish the search",
                                   notes: [error.localizedDescription])
        }
        result.candidates.removeAll { Blocklist.isBlocked(url: $0.downloadURL) }
        result.dedupe()
        // Official first, then curated, then look-alikes.
        let order: [Trust: Int] = [.official: 0, .curated: 1, .unofficial: 2]
        result.candidates = result.candidates.enumerated().sorted { a, b in
            let x = order[a.element.trust]!, y = order[b.element.trust]!
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
        if result.candidates.isEmpty && result.buildOptions.isEmpty && !result.notes.contains(where: { $0.hasPrefix("No ") }) {
            result.notes.append("No legit IPA or buildable iOS source was found. Check the open-source alternatives below, if any.")
        }
        return result
    }

    func resolve(kind: LinkKind, input: String) async throws -> ResolveResult {
        switch kind {
        case .blocked(let host):
            return ResolveResult(input: input, kind: kind, title: "Site not supported",
                                 notes: ["\(host) shares cracked or modified copies of other people's apps, so IPA Finder doesn't use it. Paste the app's official page, App Store link or GitHub link instead."])

        case .directIPA(let u):
            let name = u.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? u.lastPathComponent
            var r = ResolveResult(input: input, kind: kind, title: name, subtitle: u.host)
            r.candidates = [IPACandidate(name: name, fileName: u.lastPathComponent, downloadURL: u, source: .directLink,
                                         sourceLabel: "Direct link · \(u.host ?? "")", trust: u.host == "github.com" ? .official : .unofficial)]
            r.notes = ["This is a direct IPA link. Only install IPAs from developers you trust."]
            return r

        case .altSource(let u):
            step("Reading the AltStore source…")
            return try await resolveSource(u, input: input, kind: kind)

        case let .github(owner, repo, tag):
            var r = ResolveResult(input: input, kind: kind, title: repo, subtitle: owner)
            let found = try await resolveGitHub(owner: owner, repo: repo, tag: tag, trust: .official, into: &r, primary: true)
            if found == false {
                step("Searching other sources…")
                try await searchByName(repo, into: &r, includeAppStore: true)
            }
            return r

        case let .appStore(id, country):
            return try await resolveAppStore(id: id, country: country, input: input, kind: kind)

        case .playStore(let pkg), .fdroid(let pkg):
            return try await resolveAndroid(package: pkg, input: input, kind: kind)

        case .web(let u):
            return try await resolveWeb(u, input: input, kind: kind)

        case .search(let term):
            var r = ResolveResult(input: input, kind: kind, title: term, subtitle: "App name search")
            try await searchByName(term, into: &r, includeAppStore: true)
            return r
        }
    }

    // MARK: GitHub

    /// Returns true when it found an IPA or a buildable project.
    @discardableResult
    func resolveGitHub(owner: String, repo: String, tag: String?, trust: Trust, into r: inout ResolveResult, primary: Bool) async throws -> Bool {
        step("Checking \(owner)/\(repo) on GitHub…")
        guard let info = try await github.repo(owner, repo) else {
            if primary { r.notes.append("No GitHub repo at \(owner)/\(repo) (it may be private, renamed or deleted).") }
            return false
        }
        if primary {
            r.title = info.name
            r.subtitle = [info.owner.login, info.description].compactMap { $0 }.joined(separator: " · ")
            r.iconURL = info.owner.avatar_url.flatMap(URL.init(string:))
        }
        if Blocklist.isSuspicious(info.name + " " + (info.description ?? "")) {
            r.notes.append("\(info.full_name) looks like a modified or cracked copy of someone else's app, so it's skipped.")
            return false
        }

        step("Looking for IPA files in releases…")
        var releases: [GHRelease] = []
        if let tag, let rel = try await github.release(owner, repo, tag: tag) { releases.append(rel) }
        releases += try await github.releases(owner, repo)
        let ipas = GitHubParse.ipaCandidates(from: releases, repo: info.full_name, appName: info.name, trust: trust)
        r.candidates += ipas

        step("Checking for iOS source code…")
        let branch = info.default_branch ?? "main"
        var builds: [BuildOption] = []
        if let tree = try await github.tree(owner, repo, ref: branch) {
            let dets = ProjectDetector.detect(paths: tree.tree.map(\.path))
            for det in dets.prefix(4) {
                if builds.count >= 1 { break }
                if let opt = try await confirm(det, info: info, branch: branch, tree: tree) { builds.append(opt) }
            }
            if builds.isEmpty, tree.truncated == true, let u = URL(string: info.html_url) {
                builds.append(BuildOption(repoURL: u, displayName: info.name, ref: branch, note: "Very large repo – the factory will try to auto-detect the iOS project.", stars: info.stargazers_count))
            }
        }
        r.buildOptions += builds

        if primary {
            if ipas.isEmpty && !builds.isEmpty {
                r.notes.append("No IPA in this repo's releases, but it has \(builds[0].projectType?.displayName ?? "iOS") source code. Tap Build IPA and IPA Factory will compile an unsigned IPA for you (about 5–20 minutes).")
            } else if ipas.isEmpty {
                r.notes.append("No IPA in this repo's releases and no iOS app source code was found.")
            }
            if let b = builds.first, b.projectType?.experimental == true {
                r.notes.append("\(b.projectType!.displayName): the iOS project has to be generated, so this build may fail.")
            }
        }
        return !ipas.isEmpty || !builds.isEmpty
    }

    /// Double-checks a detection (Xcode project really targets iOS, package.json really is React Native/Expo).
    func confirm(_ det: ProjectDetector.Detection, info: GHRepo, branch: String, tree: GHTree) async throws -> BuildOption? {
        let o = info.owner.login, n = info.name
        switch det.type {
        case .xcodeProject:
            if let d = try await github.raw(o, n, ref: branch, path: det.path + "/project.pbxproj"),
               ProjectDetector.pbxprojSupportsIOS(String(decoding: d, as: UTF8.self)) == false { return nil }
        case .xcodeWorkspace:
            // check a project next to the workspace, if any
            let dir = (det.path as NSString).deletingLastPathComponent
            let prefix = dir.isEmpty ? "" : dir + "/"
            if let pj = tree.tree.first(where: { $0.path.hasPrefix(prefix) && $0.path.hasSuffix(".xcodeproj/project.pbxproj") && !$0.path.contains("Pods/")
                && $0.path.dropFirst(prefix.count).split(separator: "/").count == 2 }),
               let d = try await github.raw(o, n, ref: branch, path: pj.path),
               ProjectDetector.pbxprojSupportsIOS(String(decoding: d, as: UTF8.self)) == false { return nil }
        case .reactNative, .expo:
            if let d = try await github.raw(o, n, ref: branch, path: det.path + "package.json") {
                let k = ProjectDetector.packageJSONKind(d)
                if det.type == .reactNative && !k.reactNative { return nil }
                if det.type == .expo && !k.expo { return nil }
            }
        default: break
        }
        guard let u = URL(string: info.html_url) else { return nil }
        let path = det.path.hasSuffix("/") ? String(det.path.dropLast()) : det.path
        return BuildOption(repoURL: u, displayName: info.name, ref: branch, projectType: det.type,
                           projectPath: path.isEmpty ? nil : path, note: info.description, stars: info.stargazers_count)
    }

    // MARK: App Store

    func resolveAppStore(id: String, country: String, input: String, kind: LinkKind) async throws -> ResolveResult {
        step("Looking up the App Store listing…")
        var r = ResolveResult(input: input, kind: kind, title: "App Store app")
        var app: ITunesApp?
        for cc in Array(Set([country, "us"])) {
            if let u = URL(string: "https://itunes.apple.com/lookup?id=\(id)&country=\(cc)&entity=software"),
               let resp = try? await http.send(HTTPRequest(url: u)), resp.ok, let a = try? ITunesParse.apps(resp.data).first {
                app = a; break
            }
        }
        r.notes.append(Self.encryptedNote)
        guard let app else {
            r.notes.append("Couldn't read that App Store listing (it may be removed or region-locked).")
            return r
        }
        r.title = app.trackName
        r.subtitle = [app.artistName, app.formattedPrice, app.primaryGenreName].compactMap { $0 }.joined(separator: " · ")
        r.iconURL = (app.artworkUrl512 ?? app.artworkUrl100).flatMap(URL.init(string:))
        if let v = app.trackViewUrl, let u = URL(string: v) {
            r.related.append(RelatedLink(title: "\(app.trackName) on the App Store", subtitle: "Official, encrypted – install it from the App Store", url: u, kind: .appStore))
        }
        var devOwner: String?
        if let s = app.sellerUrl, let u = URL(string: s) {
            if case let .github(o, rp, _) = LinkClassifier.classify(u) {
                devOwner = o
                try await resolveGitHub(owner: o, repo: rp, tag: nil, trust: .official, into: &r, primary: false)
            } else if let h = u.host, h.hasSuffix(".github.io") {
                devOwner = String(h.dropLast(".github.io".count))
            } else if !Blocklist.isBlocked(url: u) {
                // The developer's website sometimes links its own IPA / GitHub
                step("Checking the developer's website…")
                if let page = try? await fetchPage(u) {
                    try await usePageLinks(page, base: u, appName: app.trackName, into: &r)
                }
            }
        }
        let term = LinkClassifier.searchTerm(fromTitle: app.trackName)
        try await searchByName(term, bundleID: app.bundleId, developerOwner: devOwner, into: &r, includeAppStore: false)
        return r
    }

    // MARK: Android

    func resolveAndroid(package pkg: String, input: String, kind: LinkKind) async throws -> ResolveResult {
        var r = ResolveResult(input: input, kind: kind, title: pkg, subtitle: "Android app")
        r.notes.append(Self.androidNote)
        step("Checking F-Droid for the source code…")
        var meta: FDroidMeta?
        if let u = URL(string: "https://gitlab.com/fdroid/fdroiddata/-/raw/master/metadata/\(pkg.pathEsc).yml"),
           let resp = try? await http.send(HTTPRequest(url: u)), resp.ok {
            meta = FDroidParse.meta(resp.text)
        }
        var name = meta?.name
        if name == nil {
            step("Reading the Google Play listing…")
            if let u = URL(string: "https://play.google.com/store/apps/details?id=\(pkg.pathEsc)&hl=en"),
               let page = try? await fetchPage(u), let t = page.title {
                let term = LinkClassifier.searchTerm(fromTitle: t)
                if !term.isEmpty, term.lowercased() != "google play" { name = term }
            }
        }
        if let name { r.title = name }
        var foundSource = false
        if let meta {
            let src = meta.sourceCode ?? meta.repo
            if let (o, rp) = FDroidParse.githubRepo(src) {
                foundSource = true
                r.subtitle = "Open source on GitHub · \(o)/\(rp)"
                try await resolveGitHub(owner: o, repo: rp, tag: nil, trust: .official, into: &r, primary: false)
                if let b = r.buildOptions.first, let t = b.projectType {
                    if t == .flutter || t == .reactNative {
                        r.notes.insert("Good news: this app is built with \(t.displayName) and includes an iOS project, so IPA Factory can build an iPhone version.", at: 1)
                    } else if t.experimental {
                        r.notes.insert("This app is \(t.displayName). IPA Factory can try to generate an iOS project, but it may fail or need code changes.", at: 1)
                    }
                } else if r.candidates.isEmpty {
                    r.notes.append("Its source code is a native Android app (Kotlin/Java), which can't be built for iPhone.")
                }
            } else if let src, src.host != nil {
                foundSource = true
                r.subtitle = "Open source · \(src.host ?? "")"
                r.buildOptions.append(BuildOption(repoURL: src, displayName: name ?? pkg, note: "Source isn't on GitHub, so it couldn't be checked first. The factory will auto-detect – it only works if the app is Flutter or React Native with an iOS folder."))
                r.related.append(RelatedLink(title: "Source code", subtitle: src.host, url: src, kind: .website))
            }
        }
        if !foundSource {
            r.notes.append("This app isn't open source (not on F-Droid), so there's no code to build an iPhone version from.")
        }
        if let name { try await searchByName(name, into: &r, includeAppStore: true) }
        return r
    }

    // MARK: Websites

    func resolveWeb(_ u: URL, input: String, kind: LinkKind) async throws -> ResolveResult {
        step("Opening \(u.host ?? "the page")…")
        let resp = try await http.send(HTTPRequest(url: u, headers: ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", "Accept": "text/html,application/json"]))
        if resp.ok, let src = AltSourceParse.source(resp.data) {
            return makeSourceResult(src, url: u, input: input, kind: .altSource(u))
        }
        var r = ResolveResult(input: input, kind: kind, title: u.host ?? "Website", subtitle: u.host)
        guard resp.ok else {
            r.notes.append("The page didn't load (HTTP \(resp.status)).")
            let guess = LinkClassifier.searchTerm(fromTitle: u.host?.split(separator: ".").dropLast().last.map(String.init) ?? "")
            if guess.count >= 3 { try await searchByName(guess, into: &r, includeAppStore: true) }
            return r
        }
        let page = HTMLParse.page(String(decoding: resp.data.prefix(3_000_000), as: UTF8.self), base: u)
        let term = LinkClassifier.searchTerm(fromTitle: page.title ?? (u.host ?? ""))
        r.title = term.isEmpty ? (u.host ?? "Website") : term
        try await usePageLinks(page, base: u, appName: r.title, into: &r)
        if r.candidates.isEmpty, term.count >= 2 {
            try await searchByName(term, into: &r, includeAppStore: true)
        }
        return r
    }

    func fetchPage(_ u: URL) async throws -> PageInfo {
        let resp = try await http.send(HTTPRequest(url: u, headers: ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", "Accept-Language": "en"]))
        guard resp.ok else { throw HTTPError.status(resp.status, "") }
        return HTMLParse.page(String(decoding: resp.data.prefix(3_000_000), as: UTF8.self), base: u)
    }

    /// Uses the IPA / GitHub / AltStore-source links an official page points to.
    func usePageLinks(_ page: PageInfo, base: URL, appName: String, into r: inout ResolveResult) async throws {
        for l in page.ipaLinks {
            r.candidates.append(IPACandidate(name: appName, fileName: l.lastPathComponent, downloadURL: l, source: .webpage,
                                             sourceLabel: "Linked from \(base.host ?? "the website")", trust: .official, pageURL: base))
        }
        for s in page.altSources.prefix(2) {
            if let sr = try? await resolveSource(s, input: s.absoluteString, kind: .altSource(s)) {
                r.candidates += sr.candidates.filter { LinkClassifier.namesMatch($0.name, appName) || sr.candidates.count <= 3 }
            }
        }
        for gh in page.githubRepos.prefix(2) {
            try await resolveGitHub(owner: gh.owner, repo: gh.repo, tag: nil, trust: .official, into: &r, primary: false)
        }
        if let id = page.appStoreIDs.first, !r.related.contains(where: { $0.kind == .appStore }),
           let u = URL(string: "https://apps.apple.com/app/id\(id)") {
            r.related.append(RelatedLink(title: "App Store version", subtitle: "Encrypted – install from the App Store", url: u, kind: .appStore))
        }
    }

    // MARK: AltStore sources

    func resolveSource(_ u: URL, input: String, kind: LinkKind) async throws -> ResolveResult {
        let resp = try await http.send(HTTPRequest(url: u))
        guard resp.ok, let src = AltSourceParse.source(resp.data) else {
            return ResolveResult(input: input, kind: kind, title: "AltStore source", notes: ["That link isn't a readable AltStore/SideStore source."])
        }
        return makeSourceResult(src, url: u, input: input, kind: kind)
    }

    func makeSourceResult(_ src: AltSourceParse.Source, url: URL, input: String, kind: LinkKind) -> ResolveResult {
        var r = ResolveResult(input: input, kind: kind, title: src.name, subtitle: "\(src.apps.count) apps · \(url.host ?? "")")
        r.candidates = src.apps.map { candidate($0, sourceName: src.name) }
        if r.candidates.isEmpty { r.notes.append("No installable apps found in this source.") }
        return r
    }

    func candidate(_ a: AltSourceApp, sourceName: String) -> IPACandidate {
        IPACandidate(name: a.name, version: a.version, fileName: a.downloadURL.lastPathComponent, downloadURL: a.downloadURL,
                     sizeBytes: a.size, source: .altSource, sourceLabel: "\(sourceName) source", trust: .curated,
                     bundleID: a.bundleID, iconURL: a.iconURL)
    }

    // MARK: search by name

    static func mentions(_ repo: GHRepo, _ term: String) -> Bool {
        let t = LinkClassifier.normalize(term)
        guard !t.isEmpty else { return false }
        let hay = LinkClassifier.normalize(repo.name + " " + (repo.description ?? ""))
        return hay.contains(t)
    }

    func searchByName(_ term: String, bundleID: String? = nil, developerOwner: String? = nil,
                      into r: inout ResolveResult, includeAppStore: Bool) async throws {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.count >= 2 else { return }

        // 1. curated AltStore/SideStore sources
        step("Searching AltStore & SideStore sources…")
        let all = await sourceCache.load(sources, http: http)
        for (srcName, apps) in all {
            for a in apps where (bundleID != nil && a.bundleID?.lowercased() == bundleID!.lowercased()) || LinkClassifier.namesMatch(a.name, term) {
                r.candidates.append(candidate(a, sourceName: srcName))
            }
        }

        var rateLimited = false
        // 2. the developer's own GitHub
        if let dev = developerOwner {
            step("Checking the developer's GitHub…")
            do {
                for repo in try await github.searchRepos("\(term) user:\(dev)", perPage: 3) {
                    try await resolveGitHub(owner: repo.owner.login, repo: repo.name, tag: nil, trust: .official, into: &r, primary: false)
                }
            } catch HTTPError.rateLimited { rateLimited = true }
        }

        // 3. GitHub repos with the same name that ship IPAs
        step("Searching GitHub for \(term)…")
        do {
            let q = term.contains(" ") ? "\"\(term)\" in:name" : "\(term) in:name"
            let repos = try await github.searchRepos(q, perPage: 10)
                .filter { $0.fork != true && LinkClassifier.namesMatch($0.name, term)
                    && !Blocklist.isSuspicious($0.name + " " + ($0.description ?? "")) }
            var checked = 0
            for repo in repos where checked < 4 {
                checked += 1
                let isDev = developerOwner?.lowercased() == repo.owner.login.lowercased()
                // Look-alike repos are only trusted when they're open source (have a licence).
                guard isDev || repo.license != nil else { continue }
                let rels = try await github.releases(repo.owner.login, repo.name, perPage: 5)
                let ipas = GitHubParse.ipaCandidates(from: rels, repo: repo.full_name, appName: repo.name, trust: isDev ? .official : .unofficial, limit: 2)
                r.candidates += ipas
                if ipas.isEmpty, ["Swift", "Objective-C", "Dart"].contains(repo.language ?? ""), let u = URL(string: repo.html_url) {
                    r.related.append(RelatedLink(title: repo.full_name, subtitle: "Open-source project (\(repo.language ?? "")) · ★\(repo.stargazers_count ?? 0) – tap to check if it can be built", url: u, kind: .repo))
                }
            }

            // 4. open-source alternatives written for iOS
            step("Looking for open-source alternatives…")
            let alts = try await github.searchRepos("\(term) ios in:name,description,topics", perPage: 8)
                .filter { $0.fork != true && $0.archived != true && ["Swift", "Objective-C", "Dart"].contains($0.language ?? "")
                    && Self.mentions($0, term)
                    && !Blocklist.isSuspicious($0.name + " " + ($0.description ?? "")) }
            for a in alts.prefix(5) {
                if let u = URL(string: a.html_url) {
                    r.related.append(RelatedLink(title: a.full_name, subtitle: "Open-source alternative · \(a.language ?? "") · ★\(a.stargazers_count ?? 0)" + (a.description.map { " – " + String($0.prefix(80)) } ?? ""), url: u, kind: .repo))
                }
            }
        } catch HTTPError.rateLimited { rateLimited = true }
        if rateLimited { r.notes.append(HTTPError.rateLimited.errorDescription!) }

        // 5. Is there an official iOS version on the App Store?
        if includeAppStore {
            let enc = term.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? term
            if let u = URL(string: "https://itunes.apple.com/search?term=\(enc)&entity=software&limit=5"),
               let resp = try? await http.send(HTTPRequest(url: u)), resp.ok,
               let apps = try? ITunesParse.apps(resp.data) {
                for a in apps.prefix(5) where LinkClassifier.namesMatch(LinkClassifier.searchTerm(fromTitle: a.trackName), term) {
                    if let v = a.trackViewUrl, let link = URL(string: v) {
                        r.related.append(RelatedLink(title: "\(a.trackName) – App Store", subtitle: "By \(a.artistName ?? "unknown") · \(a.formattedPrice ?? "") – iOS version, install it from the App Store", url: link, kind: .appStore))
                    }
                }
            }
        }
    }
}

/// Fetches the curated sources in parallel and keeps them for 30 minutes.
actor SourceCache {
    var cached: [(String, [AltSourceApp])] = []
    var key = ""
    var loadedAt = Date.distantPast

    func load(_ refs: [AltSourceRef], http: HTTPClient) async -> [(String, [AltSourceApp])] {
        let k = refs.map(\.url.absoluteString).joined(separator: "|")
        if k == key, Date().timeIntervalSince(loadedAt) < 1800, !cached.isEmpty { return cached }
        let result = await withTaskGroup(of: (Int, String, [AltSourceApp])?.self) { g -> [(String, [AltSourceApp])] in
            for (i, ref) in refs.enumerated() {
                g.addTask {
                    guard !Blocklist.isBlocked(url: ref.url),
                          let resp = try? await http.send(HTTPRequest(url: ref.url)), resp.ok,
                          let s = AltSourceParse.source(resp.data) else { return nil }
                    return (i, ref.name, s.apps)
                }
            }
            var out: [(Int, String, [AltSourceApp])] = []
            for await x in g { if let x { out.append(x) } }
            return out.sorted { $0.0 < $1.0 }.map { ($0.1, $0.2) }
        }
        cached = result; key = k; loadedAt = Date()
        return result
    }
}
