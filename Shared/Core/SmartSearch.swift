import Foundation

/// Scores how well a piece of text matches what the user asked for.
enum Relevance {
    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    }

    static func has(_ w: String, in set: Set<String>) -> Bool {
        if set.contains(w) { return true }
        guard w.count >= 4 else { return false }
        // plurals / tiny suffixes only ("editor" ~ "editors"), not "player" ~ "play"
        return set.contains { ($0.count >= 4) && (($0.hasPrefix(w) && $0.count - w.count <= 1) || (w.hasPrefix($0) && w.count - $0.count <= 1)) }
    }

    /// Same name, allowing a few extra characters ("Spotube" ~ "spotube-app", not "spotube-plugin-spotify").
    static func nameClose(_ a: String, _ b: String) -> Bool {
        let x = LinkClassifier.normalize(a), y = LinkClassifier.normalize(b)
        guard x.count >= 3, y.count >= 3 else { return !x.isEmpty && x == y }
        return x == y || (x.hasPrefix(y) && x.count - y.count <= 3) || (y.hasPrefix(x) && y.count - x.count <= 3)
    }

    /// 0 = unrelated … 1 = it's exactly the app we named.
    static func score(name: String, text: String, plan: QueryPlan) -> Double {
        let hay = words(name + " " + text)
        var best = 0.0
        for app in plan.apps where nameClose(name, app) { best = 1.0 }
        for q in plan.queries {
            let qs = words(q)
            // a single generic word ("music") says little when the user asked for "something like <app>"
            if qs.count == 1 && plan.reference != nil { continue }
            if !qs.isEmpty, qs.allSatisfy({ has($0, in: hay) }) { best = max(best, qs.count == 1 ? 0.7 : 0.9) }
        }
        if plan.reference == nil, !plan.groups.isEmpty {
            let hit = plan.groups.filter { g in g.contains { has($0.lowercased(), in: hay) } }.count
            let frac = Double(hit) / Double(plan.groups.count)
            if frac >= 0.6 { best = max(best, frac * 0.8) }
        }
        return best
    }
}

/// "I need a free video editor" → searches GitHub, the AltStore sources, F-Droid and the App Store in parallel,
/// and ranks what it finds: ready IPA, then buildable from source, then official App Store only.
public final class SmartSearch: @unchecked Sendable {
    public let resolver: Resolver
    public var planners: [QueryPlanner]
    public var now: @Sendable () -> Date = { Date() }

    public init(resolver: Resolver, planners: [QueryPlanner] = []) {
        self.resolver = resolver; self.planners = planners
    }

    var github: GitHubAPI { resolver.github }
    var http: HTTPClient { resolver.http }

    public static let refusalNote = "IPA Finder doesn't look for cracked, modded, tweaked or \"premium unlocked\" apps, or for paid apps for free. Describe the job you need done instead (for example \"video editor\" or \"music player\") and it will look for official and open-source apps."

    public static func isRefused(_ text: String) -> Bool {
        if Blocklist.isSuspicious(text) { return true }
        let t = text.lowercased()
        return t.range(of: #"\b(free (premium|pro|vip|paid)(?!-)|premium (for )?free|paid apps? (for )?free|no (subscription|paywall)s? needed|pirat\w*|torrent(ed)? ipa|jailbreak(ed)? tweaks?|mod apk|apk mod)\b"#, options: .regularExpression) != nil
    }

    // MARK: run

    public func run(_ text: String, onUpdate: @escaping @Sendable (SmartSnapshot) -> Void) async -> SmartSnapshot {
        let state = SmartState(query: text, now: now(), onUpdate: onUpdate)
        if Self.isRefused(text) { return await state.refuse(Self.refusalNote) }

        // 1. understand
        await state.phase("Understanding your request…")
        let builtIn = KeywordExpander.plan(for: text)
        var draft = builtIn
        var usedAI = false
        for p in planners {
            await state.phase("Asking \(p.name)…")
            do {
                let ai = try await withTimeout(12) { try await p.plan(for: text) }
                draft = ai.merged(with: builtIn); usedAI = true; break
            } catch {
                await state.note(error is SmartError && (error as? SmartError) == .invalidKey
                                 ? "Your Groq key was rejected, so it was skipped. Check it in Settings."
                                 : "\(p.name) didn't answer in time, so the next engine was used.")
            }
        }
        if !usedAI { draft.engine = "Built-in keywords" }
        let plan = draft
        guard !plan.queries.isEmpty || !plan.apps.isEmpty else {
            await state.note("I couldn't work out what to search for. Try a few more words, like \"offline music player\".")
            return await state.finish()
        }
        await state.setPlan(plan)

        // 2. search everywhere at once
        await withTaskGroup(of: Void.self) { g in
            g.addTask { await self.lane(.github, state) { try await self.githubLane(plan, state) } }
            g.addTask { await self.lane(.altStore, state) { try await self.altStoreLane(plan, state) } }
            g.addTask { await self.lane(.fdroid, state) { try await self.fdroidLane(plan, state) } }
            g.addTask { await self.lane(.appStore, state) { try await self.appStoreLane(plan, state) } }
        }

        // 3. wrap up
        let snap = await state.snapshot
        if snap.hits(in: .readyIPA).isEmpty && !snap.hits(in: .buildable).isEmpty {
            await state.note("No ready-made IPA turned up. The \"Can be built\" ones have iOS source code – tap Build and IPA Factory compiles an unsigned IPA for you (free, 5–25 minutes).")
        }
        if snap.hits.isEmpty { await state.note("Nothing matched. Try other words, or paste a link to the app.") }
        if plan.adFree { await state.note("Ad-free: only official apps and open-source clients are listed. IPA Finder never offers ad-removed (modded) copies of closed apps.") }
        return await state.finish()
    }

    func lane(_ lane: SearchLane, _ state: SmartState, _ work: @escaping @Sendable () async throws -> Void) async {
        await state.setLane(lane, .running)
        do {
            try await withTimeout(50) { try await work() }
            await state.setLane(lane, .done)
        } catch HTTPError.rateLimited {
            await state.setLane(lane, .failed("limit reached"))
            await state.flagRateLimit()
        } catch {
            let found = await state.found(in: lane)
            await state.setLane(lane, found > 0 ? .done : .failed("no answer"))
        }
    }

    // MARK: GitHub

    static let buildLanguages: Set<String> = ["Swift", "Objective-C", "Dart", "TypeScript", "JavaScript", "Kotlin"]
    static let libraryWords = ["library", "framework", " sdk", "swift package", "cocoapod", "wrapper", "toolkit", "boilerplate",
                               "template", "tutorial", "course", "sample code", "demo project", "example project", "cheat sheet", "awesome list"]

    static func looksLikeLibrary(_ r: GHRepo) -> Bool {
        let t = (r.name + " " + (r.description ?? "")).lowercased()
        return libraryWords.contains { t.contains($0) }
    }

    static func oneLine(_ desc: String?, _ tail: String) -> String {
        let d = (desc ?? "").trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        let short = d.count > 90 ? String(d.prefix(88)) + "…" : d
        return short.isEmpty ? tail : "\(short) – \(tail)"
    }

    func cutoffDate() -> String {
        let d = now().addingTimeInterval(-3 * 365 * 86_400)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: d)
    }

    func githubLane(_ plan: QueryPlan, _ state: SmartState) async throws {
        let cutoff = cutoffDate()
        let filters = "in:name,description,topics fork:false archived:false"
        var searches: [(String, [String])] = []
        let qs = Array(plan.queries.prefix(3))
        if let q = qs.first {
            searches.append(("\(q) ios \(filters) stars:>=5 pushed:>\(cutoff)", []))
            searches.append(("\(q) \(filters) stars:>=20 pushed:>\(cutoff)", []))
        }
        if qs.count > 1 { searches.append(("\(qs[1]) ios \(filters) stars:>=5 pushed:>\(cutoff)", [])) }
        // GitHub allows OR, so all named apps go in one search (the free search limit is 10 a minute)
        let named = Array(plan.apps.prefix(5)).filter { $0.range(of: #"^[A-Za-z0-9 ._+-]+$"#, options: .regularExpression) != nil }
        if !named.isEmpty {
            searches.append((named.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " OR ") + " in:name fork:false archived:false", named))
        }

        struct Found: Sendable { var repos: [GHRepo]; var named: [String]; var limited: Bool }
        let results = await withTaskGroup(of: Found.self) { g -> [Found] in
            for (q, names) in searches {
                g.addTask {
                    do { return Found(repos: try await self.github.searchRepos(q, perPage: names.isEmpty ? 8 : 12), named: names, limited: false) }
                    catch HTTPError.rateLimited { return Found(repos: [], named: names, limited: true) }
                    catch { return Found(repos: [], named: names, limited: false) }
                }
            }
            var all: [Found] = []
            for await r in g { all.append(r) }
            return all
        }
        let limited = results.contains { $0.limited }
        if limited && results.allSatisfy({ $0.repos.isEmpty }) { throw HTTPError.rateLimited }
        if limited { await state.flagRateLimit() }

        // merge, filter, order
        struct Cand { var repo: GHRepo; var rel: Double; var named: Bool }
        var byName: [String: Cand] = [:]
        for res in results {
            for r in res.repos {
                let key = r.full_name.lowercased()
                let topics = (r.topics ?? []).joined(separator: " ")
                if r.fork == true || r.archived == true { continue }
                if Blocklist.isSuspicious(r.name + " " + (r.description ?? "") + " " + topics) { continue }
                var namedOK = false
                if !res.named.isEmpty {
                    guard res.named.contains(where: { Relevance.nameClose(r.name, $0) }) else { continue }
                    namedOK = true
                }
                let rel = max(Relevance.score(name: r.name, text: (r.description ?? "") + " " + topics, plan: plan), 0.3)
                if let old = byName[key] { if rel > old.rel { byName[key] = Cand(repo: r, rel: rel, named: old.named || namedOK) } }
                else { byName[key] = Cand(repo: r, rel: rel, named: namedOK) }
            }
        }
        let cap = github.token == nil ? 5 : 8
        let cands = byName.values.sorted { a, b in
            if a.named != b.named { return a.named }
            if a.rel != b.rel { return a.rel > b.rel }
            return (a.repo.stargazers_count ?? 0) > (b.repo.stargazers_count ?? 0)
        }.prefix(cap)

        await withTaskGroup(of: Void.self) { g in
            for c in cands {
                g.addTask { await self.inspect(c.repo, rel: c.rel, plan: plan, lane: .github, state: state) }
            }
        }
    }

    /// Looks for an IPA in the releases, then for iOS source the factory could build.
    func inspect(_ repo: GHRepo, rel: Double, plan: QueryPlan, lane: SearchLane, state: SmartState, sourceNote: String? = nil) async {
        guard let page = URL(string: repo.html_url) else { return }
        do {
            if repo.license != nil {
                let rels = try await github.releases(repo.owner.login, repo.name, perPage: 6)
                if let ipa = GitHubParse.ipaCandidates(from: rels, repo: repo.full_name, appName: repo.name, trust: .official, limit: 1).first {
                    let note = sourceNote.map { $0 + ", also " } ?? ""
                    await state.add(SmartHit(
                        id: "gh:" + repo.full_name.lowercased(), title: repo.name,
                        summary: Self.oneLine(repo.description, "\(note)ready IPA \(ipa.version ?? "") from the project's own GitHub releases"),
                        tier: .readyIPA, lane: lane, sourceLabel: "GitHub · \(repo.full_name)", stars: repo.stargazers_count,
                        updated: ipa.published ?? repo.pushed_at.map { String($0.prefix(10)) }, sizeBytes: ipa.sizeBytes, trust: .official,
                        candidate: ipa, repoURL: page, iconURL: repo.owner.avatar_url.flatMap(URL.init(string:)), relevance: rel))
                    return
                }
            }
            guard Self.buildLanguages.contains(repo.language ?? ""), !Self.looksLikeLibrary(repo),
                  await state.takeTreeCheck(lane) else { return }
            if let opt = try await buildOption(for: repo) {
                let type = opt.projectType?.displayName ?? "iOS"
                let tail = (sourceNote.map { $0 + "; " } ?? "") + "no IPA published, but it has \(type) source – IPA Factory can build it"
                await state.add(SmartHit(
                    id: "gh:" + repo.full_name.lowercased(), title: repo.name, summary: Self.oneLine(repo.description, tail),
                    tier: .buildable, lane: lane, sourceLabel: "GitHub · \(repo.full_name)", stars: repo.stargazers_count,
                    updated: repo.pushed_at.map { String($0.prefix(10)) }, sizeBytes: nil, trust: .official,
                    build: opt, repoURL: page, iconURL: repo.owner.avatar_url.flatMap(URL.init(string:)), relevance: rel))
            }
        } catch HTTPError.rateLimited {
            await state.flagRateLimit()
        } catch {}
    }

    func buildOption(for info: GHRepo) async throws -> BuildOption? {
        let branch = info.default_branch ?? "main"
        guard let tree = try await github.tree(info.owner.login, info.name, ref: branch) else { return nil }
        let dets = ProjectDetector.detect(paths: tree.tree.map(\.path))
        for det in dets.prefix(3) {
            if let o = try await resolver.confirm(det, info: info, branch: branch, tree: tree) { return o }
        }
        return nil
    }

    // MARK: AltStore / SideStore sources

    func altStoreLane(_ plan: QueryPlan, _ state: SmartState) async throws {
        let all = await resolver.loadSources()
        var found: [(Double, SmartHit)] = []
        for (srcName, apps) in all {
            for a in apps {
                let rel = Relevance.score(name: a.name, text: (a.subtitle ?? "") + " " + (a.developer ?? ""), plan: plan)
                guard rel > 0 else { continue }
                let c = resolver.candidate(a, sourceName: srcName)
                found.append((rel, SmartHit(
                    id: "alt:" + (a.bundleID ?? a.downloadURL.absoluteString).lowercased(), title: a.name,
                    summary: Self.oneLine(a.subtitle, "ready IPA in the \(srcName) source" + (a.version.map { " (v\($0))" } ?? "")),
                    tier: .readyIPA, lane: .altStore, sourceLabel: "\(srcName) source", stars: nil, updated: nil, sizeBytes: a.size,
                    trust: .curated, candidate: c, iconURL: a.iconURL, relevance: rel)))
            }
        }
        for (_, h) in found.sorted(by: { $0.0 > $1.0 }).prefix(8) { await state.add(h) }
    }

    // MARK: F-Droid (Flutter / React Native apps can be built for iPhone)

    func fdroidLane(_ plan: QueryPlan, _ state: SmartState) async throws {
        let terms = Array(plan.queries.prefix(2))
        let pages: [[FDroidHit]] = await withTaskGroup(of: (Int, [FDroidHit]).self) { g in
            for (i, q) in terms.enumerated() {
                let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? q
                g.addTask {
                    guard let u = URL(string: "https://search.f-droid.org/?q=\(enc)&lang=en"),
                          let r = try? await self.http.send(HTTPRequest(url: u)), r.ok else { return (i, []) }
                    return (i, FDroidSearchParse.hits(r.text))
                }
            }
            var out: [(Int, [FDroidHit])] = []
            for await x in g { out.append(x) }
            return out.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
        var seen = Set<String>(), hits: [FDroidHit] = []
        for h in pages.flatMap({ $0.prefix(5) }) where seen.insert(h.package).inserted && !Blocklist.isSuspicious(h.name + " " + h.summary) { hits.append(h) }
        let take = github.token == nil ? 3 : 5
        await withTaskGroup(of: Void.self) { g in
            for h in hits.prefix(take) {
                g.addTask {
                    let rel = max(Relevance.score(name: h.name, text: h.summary, plan: plan), 0.3)
                    guard let u = URL(string: "https://gitlab.com/fdroid/fdroiddata/-/raw/master/metadata/\(h.package.pathEsc).yml"),
                          let resp = try? await self.http.send(HTTPRequest(url: u)), resp.ok else { return }
                    let meta = FDroidParse.meta(resp.text)
                    guard let (o, rp) = FDroidParse.githubRepo(meta.sourceCode ?? meta.repo) else { return }
                    do {
                        guard let info = try await self.github.repo(o, rp), !Blocklist.isSuspicious(info.name + " " + (info.description ?? "")) else { return }
                        var i = info; if i.description == nil || i.description!.isEmpty { i.description = h.summary }
                        await self.inspectAndroidProject(i, rel: rel, plan: plan, state: state)
                    } catch HTTPError.rateLimited { await state.flagRateLimit() } catch {}
                }
            }
        }
    }

    /// Only cross-platform projects (Flutter, React Native, …) are useful from an Android listing; native Android is skipped.
    func inspectAndroidProject(_ info: GHRepo, rel: Double, plan: QueryPlan, state: SmartState) async {
        guard let page = URL(string: info.html_url) else { return }
        do {
            guard await state.takeTreeCheck(.fdroid), let opt = try await buildOption(for: info),
                  let t = opt.projectType, [.flutter, .reactNative, .xcodeProject, .xcodeWorkspace, .xcodegen].contains(t) else {
                await state.skippedAndroid(); return
            }
            let rels = try await github.releases(info.owner.login, info.name, perPage: 6)
            if info.license != nil, let ipa = GitHubParse.ipaCandidates(from: rels, repo: info.full_name, appName: info.name, trust: .official, limit: 1).first {
                await state.add(SmartHit(
                    id: "gh:" + info.full_name.lowercased(), title: info.name,
                    summary: Self.oneLine(info.description, "open-source F-Droid app that also publishes an iPhone IPA \(ipa.version ?? "")"),
                    tier: .readyIPA, lane: .fdroid, sourceLabel: "F-Droid → GitHub · \(info.full_name)", stars: info.stargazers_count,
                    updated: ipa.published ?? info.pushed_at.map { String($0.prefix(10)) }, sizeBytes: ipa.sizeBytes, trust: .official,
                    candidate: ipa, repoURL: page, iconURL: info.owner.avatar_url.flatMap(URL.init(string:)), relevance: rel))
            } else {
                await state.add(SmartHit(
                    id: "gh:" + info.full_name.lowercased(), title: info.name,
                    summary: Self.oneLine(info.description, "open-source Android app on F-Droid built with \(t.displayName) – it has an iOS project, so IPA Factory can build an iPhone version"),
                    tier: .buildable, lane: .fdroid, sourceLabel: "F-Droid → GitHub · \(info.full_name)", stars: info.stargazers_count,
                    updated: info.pushed_at.map { String($0.prefix(10)) }, trust: .official, build: opt, repoURL: page,
                    iconURL: info.owner.avatar_url.flatMap(URL.init(string:)), relevance: rel))
            }
        } catch HTTPError.rateLimited { await state.flagRateLimit() } catch {}
    }

    // MARK: App Store (names the official app)

    func appStoreLane(_ plan: QueryPlan, _ state: SmartState) async throws {
        struct Term: Sendable { var text: String; var exact: Bool }
        var terms: [Term] = []
        if let r = plan.reference { terms.append(Term(text: r, exact: true)) }
        terms += plan.queries.prefix(2).map { Term(text: $0, exact: false) }
        await withTaskGroup(of: Void.self) { g in
            for t in terms {
                g.addTask {
                    let enc = t.text.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? t.text
                    guard let u = URL(string: "https://itunes.apple.com/search?term=\(enc)&entity=software&limit=6&country=us"),
                          let resp = try? await self.http.send(HTTPRequest(url: u)), resp.ok,
                          let apps = try? ITunesParse.apps(resp.data) else { return }
                    let picks: [ITunesApp] = t.exact
                        ? Array(apps.filter { LinkClassifier.namesMatch(LinkClassifier.searchTerm(fromTitle: $0.trackName), t.text) }.prefix(1))
                        : Array(apps.prefix(3))
                    for a in picks where !Blocklist.isSuspicious(a.trackName) {
                        guard let v = a.trackViewUrl, let link = URL(string: v) else { continue }
                        var bits = [(t.exact ? "the official app by " : "App Store app by ") + (a.artistName ?? "its developer")]
                        if let p = a.formattedPrice { bits.append(p) }
                        if let r = a.averageUserRating, let c = a.userRatingCount, c > 0 { bits.append(String(format: "%.1f★ (%d ratings)", r, c)) }
                        let line = bits.joined(separator: " · ") + " – install from the App Store; it's encrypted, so it can't be made into an IPA"
                        await state.add(SmartHit(
                            id: "as:\(a.trackId ?? abs(a.trackName.hashValue))", title: a.trackName, summary: line,
                            tier: .officialStore, lane: .appStore, sourceLabel: "App Store", stars: nil,
                            updated: a.currentVersionReleaseDate.map { String($0.prefix(10)) },
                            sizeBytes: a.fileSizeBytes.flatMap { Int64($0) }, trust: .official, storeURL: link,
                            iconURL: (a.artworkUrl512 ?? a.artworkUrl100).flatMap(URL.init(string:)), relevance: t.exact ? 0.9 : 0.4))
                    }
                }
            }
        }
    }
}

// MARK: shared state

actor SmartState {
    private(set) var snapshot: SmartSnapshot
    private var store: [String: SmartHit] = [:]
    private let now: Date
    private let onUpdate: @Sendable (SmartSnapshot) -> Void
    private var treeChecks: [SearchLane: Int] = [.github: 5, .fdroid: 4]
    private var rateLimited = false
    private var skipped = 0

    init(query: String, now: Date, onUpdate: @escaping @Sendable (SmartSnapshot) -> Void) {
        self.snapshot = SmartSnapshot(query: query); self.now = now; self.onUpdate = onUpdate
    }

    private func emit() {
        snapshot.hits = SmartRank.ranked(Array(store.values), now: now)
        for l in SearchLane.allCases { snapshot.lanes[l]?.found = store.values.filter { $0.lane == l }.count }
        onUpdate(snapshot)
    }

    func phase(_ s: String) { snapshot.phase = s; emit() }
    func note(_ s: String) { if !snapshot.notes.contains(s) { snapshot.notes.append(s); emit() } }
    func setPlan(_ p: QueryPlan) { snapshot.plan = p; emit() }
    func setLane(_ l: SearchLane, _ s: LaneStatus) { snapshot.lanes[l]?.status = s; emit() }
    func found(in l: SearchLane) -> Int { store.values.filter { $0.lane == l }.count }
    func skippedAndroid() { skipped += 1 }

    func takeTreeCheck(_ l: SearchLane) -> Bool {
        guard let n = treeChecks[l], n > 0 else { return false }
        treeChecks[l] = n - 1; return true
    }

    func flagRateLimit() {
        guard !rateLimited else { return }
        rateLimited = true
        snapshot.notes.append("GitHub's free hourly limit was reached, so some results may be missing. Add your GitHub token in Settings (it raises the limit from 60 to 5,000 lookups an hour).")
        emit()
    }

    func add(_ hit: SmartHit) {
        if Blocklist.isBlocked(url: hit.candidate?.downloadURL) || Blocklist.isSuspicious(hit.title) { return }
        if let old = store[hit.id] {
            if hit.tier < old.tier || (hit.tier == old.tier && SmartRank.score(hit, now: now) > SmartRank.score(old, now: now)) { store[hit.id] = hit }
        } else {
            let key = LinkClassifier.normalize(hit.title)
            if let dup = store.values.first(where: { $0.tier == hit.tier && $0.lane != .appStore && LinkClassifier.normalize($0.title) == key }) {
                if SmartRank.score(hit, now: now) > SmartRank.score(dup, now: now) { store[dup.id] = nil; store[hit.id] = hit }
            } else { store[hit.id] = hit }
        }
        emit()
    }

    func refuse(_ message: String) -> SmartSnapshot {
        snapshot.refused = true; snapshot.finished = true; snapshot.notes = [message]
        for l in SearchLane.allCases { snapshot.lanes[l]?.status = .done }
        onUpdate(snapshot)
        return snapshot
    }

    func finish() -> SmartSnapshot {
        if skipped > 0 { snapshot.notes.append("\(skipped) Android-only app\(skipped == 1 ? "" : "s") from F-Droid skipped – native Android code can't be built for iPhone.") }
        snapshot.finished = true
        emit()
        return snapshot
    }
}
