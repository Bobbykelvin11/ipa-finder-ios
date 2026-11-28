import XCTest
@testable import IPAFinderCore

// MARK: built-in keyword AI

final class KeywordExpanderTests: XCTestCase {
    func testFreeVideoEditor() {
        let p = KeywordExpander.plan(for: "free video editor")
        XCTAssertEqual(p.queries.first, "video editor")
        XCTAssertFalse(p.queries.contains { $0.contains("free") }, "filler words are dropped")
        XCTAssertTrue(p.queries.contains("video editing") || p.queries.contains("movie editor"), "synonyms are added")
        XCTAssertNil(p.reference)
        XCTAssertFalse(p.adFree)
        XCTAssertEqual(p.groups.count, 2)
        XCTAssertEqual(p.engine, "Built-in keywords")
    }

    func testSpotifyLike() {
        let p = KeywordExpander.plan(for: "Spotify-like music app")
        XCTAssertEqual(p.reference, "Spotify")
        XCTAssertTrue(p.apps.contains("Spotube"))
        XCTAssertTrue(p.queries.contains("music streaming client"))
        XCTAssertFalse(p.queries.contains("music"), "a bare generic word is too noisy next to a reference app")
        XCTAssertFalse(p.queries.contains { $0.lowercased().contains("spotify") && $0.contains("like") })
    }

    func testAdFreeYouTube() {
        let p = KeywordExpander.plan(for: "ad-free YouTube player")
        XCTAssertTrue(p.adFree)
        XCTAssertEqual(p.reference, "YouTube")
        XCTAssertTrue(p.apps.contains("Yattee"))
        XCTAssertTrue(p.queries.contains("youtube client"))
    }

    func testLongestKnownAppWins() {
        XCTAssertEqual(KeywordExpander.plan(for: "something like youtube music").reference, "YouTube Music")
    }

    func testEverydayLikeIsNotAnApp() {
        let p = KeywordExpander.plan(for: "I'd like a video editor")
        XCTAssertNil(p.reference)
        XCTAssertEqual(p.queries.first, "video editor")
    }

    func testUnknownReferenceApp() {
        let p = KeywordExpander.plan(for: "alternative to Foobar for notes")
        XCTAssertEqual(p.reference, "Foobar")
        XCTAssertTrue(p.queries.contains("foobar client"))
        XCTAssertTrue(p.apps.contains("Foobar"))
    }

    func testSingleWordIsTreatedAsAppName() {
        let p = KeywordExpander.plan(for: "yattee")
        XCTAssertTrue(p.apps.contains("Yattee"))
        XCTAssertEqual(p.queries.first, "yattee")
    }

    func testEmulatorExample() {
        let p = KeywordExpander.plan(for: "retro game emulator")
        XCTAssertTrue(p.queries.contains { $0.contains("emulator") })
    }
}

// MARK: safety

final class SmartSafetyTests: XCTestCase {
    func testPiracyRequestsAreRefused() {
        for t in ["cracked spotify premium", "YouTube++ for iphone", "modded instagram", "premium unlocked video editor",
                  "paid apps for free", "free premium netflix", "tweaked youtube ipa", "decrypted ipa of tiktok"] {
            XCTAssertTrue(SmartSearch.isRefused(t), t)
        }
        for t in ["free video editor", "ad-free YouTube player", "Spotify-like music app", "open source pdf reader", "free premium-quality photo editor"] {
            XCTAssertFalse(SmartSearch.isRefused(t), t)
        }
    }

    func testRefusedRequestMakesNoNetworkCalls() async {
        let http = MockHTTP()
        let smart = SmartSearch(resolver: Resolver(http: http, sources: []))
        let snap = await smart.run("cracked spotify premium") { _ in }
        XCTAssertTrue(snap.refused)
        XCTAssertTrue(snap.finished)
        XCTAssertTrue(snap.hits.isEmpty)
        XCTAssertTrue(http.requests.isEmpty)
        XCTAssertTrue(snap.notes.first?.contains("cracked") == true)
    }

    func testAIAnswersAreSanitised() throws {
        let p = try QueryPlan.parse("""
        Sure! ```json
        {"intent":"edit videos","queries":["video editor","YouTube++ tweaked","cracked capcut","  video cutter  ","video editor"],
         "apps":["Shotcut","Spotify premium unlocked","appdb.to"],"reference":"CapCut","ad_free":true}
        ```
        """, engine: "Groq")
        XCTAssertEqual(p.queries, ["video editor", "video cutter"])
        XCTAssertEqual(p.apps, ["Shotcut"])
        XCTAssertEqual(p.reference, "CapCut")
        XCTAssertTrue(p.adFree)
        XCTAssertEqual(p.engine, "Groq")
    }

    func testUnreadableAnswerThrows() {
        XCTAssertThrowsError(try QueryPlan.parse("I can't help with that", engine: "Groq"))
        XCTAssertThrowsError(try QueryPlan.parse(#"{"intent":"refused","queries":[],"apps":[]}"#, engine: "Groq"))
    }

    func testMergeKeepsAIFirst() {
        let ai = QueryPlan(intent: "x", queries: ["a b", "c d"], apps: ["App1"], engine: "Groq")
        let bi = QueryPlan(intent: "y", queries: ["c d", "e f"], apps: ["App2"], reference: "Spotify", groups: [["e"]], engine: "Built-in keywords")
        let m = ai.merged(with: bi)
        XCTAssertEqual(m.queries, ["a b", "c d", "e f"])
        XCTAssertEqual(m.apps, ["App1", "App2"])
        XCTAssertEqual(m.reference, "Spotify")
        XCTAssertEqual(m.engine, "Groq")
    }
}

// MARK: Groq

final class GroqPlannerTests: XCTestCase {
    func completion(_ content: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": content]]]])
        return String(decoding: data, as: UTF8.self)
    }

    func testSendsKeyAndParsesAnswer() async throws {
        let http = MockHTTP()
        http.on("https://api.groq.com/openai/v1/chat/completions", 200,
                completion(#"{"intent":"watch youtube","queries":["youtube client","invidious"],"apps":["Yattee"],"reference":"YouTube","ad_free":true}"#))
        let plan = try await GroqPlanner(http: http, apiKey: " gsk_test ").plan(for: "ad-free YouTube player")
        XCTAssertEqual(plan.queries, ["youtube client", "invidious"])
        XCTAssertEqual(plan.engine, "Groq")
        let req = try XCTUnwrap(http.requests.last)
        XCTAssertEqual(req.method, "POST")
        XCTAssertEqual(req.headers["Authorization"], "Bearer gsk_test")
        let body = String(decoding: req.body ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("ad-free YouTube player"))
        XCTAssertTrue(body.contains("json_object"))
    }

    func testRejectedKey() async {
        let http = MockHTTP()
        http.on("https://api.groq.com/", 401, #"{"error":{"message":"Invalid API Key"}}"#)
        do { _ = try await GroqPlanner(http: http, apiKey: "bad").plan(for: "x"); XCTFail() }
        catch { XCTAssertEqual(error as? SmartError, .invalidKey) }
    }

    func testServerErrorTriesNextModelThenFails() async {
        let http = MockHTTP()
        http.on("https://api.groq.com/", 503, "{}")
        do { _ = try await GroqPlanner(http: http, apiKey: "k").plan(for: "x"); XCTFail() } catch {}
        XCTAssertEqual(http.requests.count, 2, "falls back to the second model once")
    }

    func testNoKey() async {
        do { _ = try await GroqPlanner(http: MockHTTP(), apiKey: "  ").plan(for: "x"); XCTFail() }
        catch { XCTAssertEqual(error as? SmartError, .noKey) }
    }

    func testSearchUsesAIWhenItWorksAndFallsBackWhenNot() async {
        let http = MockHTTP()
        http.on("https://api.groq.com/", 200, completion(#"{"intent":"cut clips","queries":["clip trimmer"],"apps":[],"reference":""}"#))
        http.on("https://api.github.com/search/repositories", 200, #"{"total_count":0,"items":[]}"#)
        http.on("https://itunes.apple.com/search", 200, #"{"resultCount":0,"results":[]}"#)
        let r = Resolver(http: http, sources: [])
        var snap = await SmartSearch(resolver: r, planners: [GroqPlanner(http: http, apiKey: "k")]).run("free video editor") { _ in }
        XCTAssertEqual(snap.plan?.engine, "Groq")
        XCTAssertEqual(snap.plan?.queries.first, "clip trimmer")
        XCTAssertTrue(snap.plan?.queries.contains("video editor") == true, "built-in queries still fill the gaps")

        let bad = MockHTTP()
        bad.on("https://api.groq.com/", 401, "{}")
        bad.on("https://api.github.com/search/repositories", 200, #"{"total_count":0,"items":[]}"#)
        bad.on("https://itunes.apple.com/search", 200, #"{"resultCount":0,"results":[]}"#)
        snap = await SmartSearch(resolver: Resolver(http: bad, sources: []), planners: [GroqPlanner(http: bad, apiKey: "k")]).run("free video editor") { _ in }
        XCTAssertEqual(snap.plan?.engine, "Built-in keywords")
        XCTAssertTrue(snap.notes.contains { $0.contains("Groq key was rejected") })
    }
}

// MARK: F-Droid search page

final class FDroidSearchParseTests: XCTestCase {
    func testParsesResults() {
        let html = """
        <a class="package-header" href="https://f-droid.org/en/packages/org.fl.cut">
          <img class="package-icon" src="x.png" />
          <div class="package-info"><h4 class="package-name">
              Flutter &amp; Cut
            </h4>
            <div class="package-desc"><span class="package-summary">Trim videos &quot;fast&quot;</span><span class="package-license">MIT</span></div></div>
        </a>
        <a class="package-header" href="https://f-droid.org/en/packages/org.native.app/">
          <div><h4 class="package-name">Native</h4><span class="package-summary">Android only</span></div>
        </a>
        """
        let hits = FDroidSearchParse.hits(html)
        XCTAssertEqual(hits.map(\.package), ["org.fl.cut", "org.native.app"])
        XCTAssertEqual(hits[0].name, "Flutter & Cut")
        XCTAssertEqual(hits[0].summary, "Trim videos \"fast\"")
        XCTAssertEqual(hits[0].license, "MIT")
    }
}

// MARK: the whole search

final class SmartSearchTests: XCTestCase {
    let gh = "https://api.github.com"
    var http: MockHTTP!
    var smart: SmartSearch!

    func repo(_ owner: String, _ name: String, stars: Int, desc: String, lang: String = "Swift", license: Bool = true, pushed: String = "2026-10-20T10:00:00Z") -> String {
        """
        {"name":"\(name)","full_name":"\(owner)/\(name)","html_url":"https://github.com/\(owner)/\(name)","description":"\(desc)",
         "default_branch":"main","stargazers_count":\(stars),"fork":false,"archived":false,"language":"\(lang)",
         "license":\(license ? "{\"spdx_id\":\"MIT\",\"name\":\"MIT\"}" : "null"),"pushed_at":"\(pushed)",
         "owner":{"login":"\(owner)","avatar_url":"https://avatars.githubusercontent.com/u/1"}}
        """
    }

    override func setUp() {
        http = MockHTTP()
        http.on("https://source.test/apps.json", 200, """
        {"name":"Mock Source","apps":[
          {"name":"ClipCutter","bundleIdentifier":"x.clip","subtitle":"Simple video editor for iPhone","versions":[{"version":"3.1","downloadURL":"https://cdn.test/clipcutter.ipa","size":7340032}]},
          {"name":"Retro Box","bundleIdentifier":"x.retro","subtitle":"Game emulator","downloadURL":"https://cdn.test/retro.ipa"}]}
        """)
        let results = [
            repo("dev", "Alpha", stars: 1200, desc: "Open-source video editor for iOS"),
            repo("dev", "Beta", stars: 300, desc: "Video editor made with SwiftUI"),
            repo("evil", "EditorPlusPlus", stars: 9000, desc: "Video editor++ premium unlocked"),
            repo("lib", "VideoEditorKit", stars: 5000, desc: "Video editor SDK library for your app"),
            repo("nolic", "Gamma", stars: 80, desc: "Video editor with a release", license: false),
        ].joined(separator: ",")
        http.on("\(gh)/search/repositories", 200, "{\"total_count\":5,\"items\":[\(results)]}")
        // Alpha: ready IPA
        http.on("\(gh)/repos/dev/Alpha/releases?", 200, releasesJSON(["Alpha-iOS.ipa", "Alpha-macOS.dmg"], tag: "v2.0"))
        // Beta: no IPA, iOS source
        http.on("\(gh)/repos/dev/Beta/releases?", 200, "[]")
        http.on("\(gh)/repos/dev/Beta/git/trees/main", 200, treeJSON(["Beta.xcodeproj/project.pbxproj", "Beta/ContentView.swift"]))
        http.on("https://raw.githubusercontent.com/dev/Beta/main/Beta.xcodeproj/project.pbxproj", 200, "SDKROOT = iphoneos;")
        // Gamma has a release IPA but no licence → never a ready hit
        http.on("\(gh)/repos/nolic/Gamma/releases?", 200, releasesJSON(["Gamma.ipa"], tag: "v1"))
        // iTunes
        http.on("https://itunes.apple.com/search", 200, """
        {"resultCount":1,"results":[{"trackId":1,"trackName":"BigEdit - Video Editor","artistName":"Big Co","trackViewUrl":"https://apps.apple.com/us/app/bigedit/id1","formattedPrice":"Free","averageUserRating":4.6,"userRatingCount":1200,"fileSizeBytes":"90000000","currentVersionReleaseDate":"2026-11-01T00:00:00Z"}]}
        """)
        // F-Droid: one Flutter app (buildable), one native Android app (skipped)
        http.on("https://search.f-droid.org/", 200, """
        <a class="package-header" href="https://f-droid.org/en/packages/org.fl.cut"><h4 class="package-name">Flutter Cut</h4><span class="package-summary">Video editor built with Flutter</span><span class="package-license">MIT</span></a>
        <a class="package-header" href="https://f-droid.org/en/packages/org.native.app"><h4 class="package-name">Native Cut</h4><span class="package-summary">Video editor for Android</span></a>
        """)
        http.on("https://gitlab.com/fdroid/fdroiddata/-/raw/master/metadata/org.fl.cut.yml", 200, "AutoName: Flutter Cut\nSourceCode: https://github.com/dev/fluttercut\n")
        http.on("\(gh)/repos/dev/fluttercut", 200, repo("dev", "fluttercut", stars: 150, desc: "Video editor built with Flutter", lang: "Dart"))
        http.on("\(gh)/repos/dev/fluttercut/releases?", 200, "[]")
        http.on("\(gh)/repos/dev/fluttercut/git/trees/main", 200, treeJSON(["pubspec.yaml", "lib/main.dart", "ios/Runner.xcodeproj/project.pbxproj"]))
        http.on("https://gitlab.com/fdroid/fdroiddata/-/raw/master/metadata/org.native.app.yml", 200, "AutoName: Native Cut\nSourceCode: https://github.com/dev/nativecut\n")
        http.on("\(gh)/repos/dev/nativecut", 200, repo("dev", "nativecut", stars: 60, desc: "Video editor for Android", lang: "Kotlin"))
        http.on("\(gh)/repos/dev/nativecut/git/trees/main", 200, treeJSON(["app/build.gradle", "app/src/main/java/Main.kt"]))

        let src = AltSourceRef(name: "Mock Source", url: URL(string: "https://source.test/apps.json")!)
        smart = SmartSearch(resolver: Resolver(http: http, sources: [src]))
        smart.now = { ISO8601DateFormatter().date(from: "2026-11-28T12:00:00Z")! }
    }

    func testRanksReadyThenBuildableThenAppStore() async {
        let snap = await smart.run("free video editor") { _ in }
        XCTAssertTrue(snap.finished)
        let tiers = snap.hits.map(\.tier)
        XCTAssertEqual(tiers, tiers.sorted(), "ready IPA, then buildable, then App Store only")
        XCTAssertTrue(Set(tiers).isSuperset(of: [.readyIPA, .buildable, .officialStore]))

        let titles = snap.hits.map(\.title)
        XCTAssertTrue(titles.contains("Alpha"))
        XCTAssertTrue(titles.contains("ClipCutter"))
        XCTAssertTrue(titles.contains("Beta"))
        XCTAssertTrue(titles.contains("fluttercut"))
        XCTAssertTrue(titles.contains("BigEdit - Video Editor"))
        // safety / quality filters
        XCTAssertFalse(titles.contains("EditorPlusPlus"), "modded/'unlocked' repos never appear")
        XCTAssertFalse(titles.contains("VideoEditorKit"), "SDKs and libraries are not apps")
        XCTAssertFalse(titles.contains("nativecut"), "native Android apps can't be built for iPhone")
        XCTAssertFalse(titles.contains("Retro Box"), "unrelated AltStore apps are left out")
        XCTAssertFalse(snap.hits.contains { $0.id == "gh:nolic/gamma" && $0.tier == .readyIPA }, "an IPA from a repo without a licence isn't offered")
        XCTAssertTrue(snap.notes.contains { $0.contains("Android-only") })
    }

    func testEveryHitShowsStarsDateSizeAndExplanation() async {
        let snap = await smart.run("free video editor") { _ in }
        let alpha = snap.hits.first { $0.title == "Alpha" }!
        XCTAssertEqual(alpha.stars, 1200)
        XCTAssertEqual(alpha.updated, "2026-10-01")
        XCTAssertEqual(alpha.sizeBytes, 1_048_576)
        XCTAssertEqual(alpha.candidate?.fileName, "Alpha-iOS.ipa")
        XCTAssertTrue(alpha.summary.contains("ready IPA"))
        XCTAssertEqual(alpha.trust, .official)

        let beta = snap.hits.first { $0.title == "Beta" }!
        XCTAssertEqual(beta.tier, .buildable)
        XCTAssertEqual(beta.build?.projectType, .xcodeProject)
        XCTAssertEqual(beta.stars, 300)
        XCTAssertEqual(beta.updated, "2026-10-20")
        XCTAssertTrue(beta.summary.contains("IPA Factory can build"))

        let clip = snap.hits.first { $0.title == "ClipCutter" }!
        XCTAssertEqual(clip.tier, .readyIPA)
        XCTAssertEqual(clip.sizeBytes, 7_340_032)
        XCTAssertEqual(clip.trust, .curated)
        XCTAssertTrue(clip.summary.contains("Mock Source"))

        let flutter = snap.hits.first { $0.title == "fluttercut" }!
        XCTAssertEqual(flutter.tier, .buildable)
        XCTAssertEqual(flutter.lane, .fdroid)
        XCTAssertEqual(flutter.build?.projectType, .flutter)

        let store = snap.hits.first { $0.tier == .officialStore }!
        XCTAssertEqual(store.sizeBytes, 90_000_000)
        XCTAssertEqual(store.updated, "2026-11-01")
        XCTAssertTrue(store.summary.contains("encrypted"))
        XCTAssertNil(store.candidate, "App Store apps are never offered as IPAs")

        for h in snap.hits { XCTAssertFalse(h.summary.isEmpty); XCTAssertTrue(h.candidate != nil || h.build != nil || h.storeURL != nil) }
    }

    func testLiveProgressReportsLanesAndFoundCount() async {
        final class Box: @unchecked Sendable { var snaps: [SmartSnapshot] = []; let l = NSLock(); func add(_ s: SmartSnapshot) { l.lock(); snaps.append(s); l.unlock() } }
        let box = Box()
        let final = await smart.run("free video editor") { box.add($0) }
        XCTAssertGreaterThan(box.snaps.count, 5)
        XCTAssertNil(box.snaps.first?.plan, "starts by understanding the request")
        XCTAssertNotNil(box.snaps.dropFirst(2).first?.plan)
        XCTAssertTrue(box.snaps.contains { $0.progressLine.hasPrefix("Searching") && $0.progressLine.contains("GitHub") })
        XCTAssertTrue(box.snaps.contains { $0.progressLine.contains("found") && !$0.finished })
        XCTAssertEqual(box.snaps.filter { $0.found > 0 }.first.map { $0.found > 0 }, true, "results appear while it is still running")
        XCTAssertEqual(final.progressLine, "Done – found \(final.found)")
        for lane in SearchLane.allCases { XCTAssertEqual(final.lanes[lane]?.status, .done, lane.title) }
        XCTAssertEqual(final.lanes[.altStore]?.found, 1)
        XCTAssertEqual(final.lanes[.appStore]?.found, 1)
        XCTAssertGreaterThanOrEqual(final.lanes[.github]?.found ?? 0, 2)
    }

    func testNamedReferenceAppsAreLookedUp() async {
        http.on("\(gh)/search/repositories", 200, "{\"total_count\":1,\"items\":[\(repo("team", "spotube", stars: 51000, desc: "Open source music streaming app"))]}")
        http.on("\(gh)/repos/team/spotube/releases?", 200, releasesJSON(["Spotube-iOS.ipa"], tag: "v5"))
        http.on("https://itunes.apple.com/search", 200, """
        {"resultCount":2,"results":[{"trackId":324684580,"trackName":"Spotify: Music and Podcasts","artistName":"Spotify","trackViewUrl":"https://apps.apple.com/us/app/spotify/id324684580"},
                                    {"trackId":9,"trackName":"Spotube – Offline Music Player","artistName":"Someone Else","trackViewUrl":"https://apps.apple.com/us/app/x/id9"}]}
        """)
        let snap = await smart.run("Spotify-like music app") { _ in }
        XCTAssertEqual(snap.plan?.reference, "Spotify")
        XCTAssertEqual(snap.hits.first?.title, "spotube")
        XCTAssertEqual(snap.hits.first?.tier, .readyIPA)
        let store = snap.hits(in: .officialStore)
        XCTAssertTrue(store.contains { $0.title.hasPrefix("Spotify") })
        XCTAssertEqual(store.first?.title, "Spotify: Music and Podcasts", "the app named by the user comes first")
        XCTAssertTrue(store.first!.summary.contains("the official app by Spotify"))
        XCTAssertFalse(store.dropFirst().contains { $0.summary.contains("official app") }, "other App Store apps are not called official")
    }

    func testAdFreeRequestAddsSafetyNote() async {
        let snap = await smart.run("ad-free YouTube player") { _ in }
        XCTAssertTrue(snap.plan?.adFree == true)
        XCTAssertTrue(snap.notes.contains { $0.contains("never offers ad-removed") })
    }

    func testRateLimitIsReportedNotHidden() async {
        http.on("\(gh)/search/repositories", 403, #"{"message":"API rate limit exceeded"}"#, headers: ["x-ratelimit-remaining": "0"])
        let snap = await smart.run("free video editor") { _ in }
        XCTAssertTrue(snap.notes.contains { $0.contains("free hourly limit") })
        XCTAssertTrue(snap.hits.contains { $0.tier == .officialStore }, "the other sources still answer")
        XCTAssertTrue(snap.hits.contains { $0.title == "ClipCutter" })
    }

    func testRankingScoresPreferNewerAndPopular() {
        let now = ISO8601DateFormatter().date(from: "2026-11-28T12:00:00Z")!
        func hit(_ stars: Int?, _ upd: String?, trust: Trust = .official) -> SmartHit {
            SmartHit(id: "\(stars ?? 0)\(upd ?? "")", title: "t", summary: "s", tier: .readyIPA, lane: .github, sourceLabel: "x",
                     stars: stars, updated: upd, trust: trust, relevance: 0.9)
        }
        XCTAssertGreaterThan(SmartRank.score(hit(5000, "2026-10-01"), now: now), SmartRank.score(hit(50, "2026-10-01"), now: now))
        XCTAssertGreaterThan(SmartRank.score(hit(500, "2026-10-01"), now: now), SmartRank.score(hit(500, "2022-01-01"), now: now))
    }

    func testAppStoreBlockIsShort() {
        let now = Date()
        let hits = (0..<8).map { i in SmartHit(id: "as\(i)", title: "App\(i)", summary: "s", tier: .officialStore, lane: .appStore, sourceLabel: "App Store", relevance: 0.4) }
        XCTAssertEqual(SmartRank.ranked(hits, now: now).count, 3)
    }
}
