import XCTest
@testable import IPAFinderCore
import IPAFinderZip
import ZIPFoundation

final class GitHubLinkTests: XCTestCase {
    func p(_ s: String) -> GitHubLink? { GitHubLink.parse(URL(string: s)!) }

    func testRepoReleaseAndAssetLinks() {
        XCTAssertEqual(p("https://github.com/ish-app/ish"), .repo(owner: "ish-app", repo: "ish", ref: nil))
        XCTAssertEqual(p("https://github.com/ish-app/ish.git"), .repo(owner: "ish-app", repo: "ish", ref: nil))
        XCTAssertEqual(p("https://github.com/o/r/tree/dev/src"), .repo(owner: "o", repo: "r", ref: "dev"))
        XCTAssertEqual(p("https://github.com/o/r/issues/4"), .repo(owner: "o", repo: "r", ref: nil))
        XCTAssertEqual(p("https://github.com/o/r/releases"), .releases(owner: "o", repo: "r"))
        XCTAssertEqual(p("https://github.com/o/r/releases/latest"), .releases(owner: "o", repo: "r"))
        XCTAssertEqual(p("https://github.com/ish-app/ish/releases/tag/builds/813"), .release(owner: "ish-app", repo: "ish", tag: "builds/813"))
        let u = URL(string: "https://github.com/o/r/releases/download/v1.2/App.ipa")!
        XCTAssertEqual(GitHubLink.parse(u), .asset(owner: "o", repo: "r", tag: "v1.2", file: "App.ipa", url: u))
        let slash = URL(string: "https://github.com/ish-app/ish/releases/download/builds/813/iSH.ipa")!
        XCTAssertEqual(GitHubLink.parse(slash), .asset(owner: "ish-app", repo: "ish", tag: "builds/813", file: "iSH.ipa", url: slash))
        XCTAssertNil(p("https://github.com/settings/tokens"))
        XCTAssertNil(p("https://example.com/o/r"))
    }

    func testBlobRawAndRawHost() {
        guard case let .file(o, r, ref, path, raw)? = p("https://github.com/o/r/blob/main/build/My%20App.ipa") else { return XCTFail() }
        XCTAssertEqual([o, r, ref, path], ["o", "r", "main", "build/My App.ipa"])
        XCTAssertEqual(raw.absoluteString, "https://github.com/o/r/raw/main/build/My%20App.ipa", "blob links become raw download links")
        guard case let .file(_, _, ref2, path2, raw2)? = p("https://raw.githubusercontent.com/o/r/refs/heads/main/out/App.ipa") else { return XCTFail() }
        XCTAssertEqual(ref2, "main"); XCTAssertEqual(path2, "out/App.ipa")
        XCTAssertEqual(raw2.host, "raw.githubusercontent.com")
        guard case .file? = p("https://github.com/o/r/raw/v2/App.ipa") else { return XCTFail() }
    }

    func testActionsLinks() {
        XCTAssertEqual(p("https://github.com/o/r/actions"), .actions(owner: "o", repo: "r"))
        XCTAssertEqual(p("https://github.com/o/r/actions/workflows/build.yml"), .actions(owner: "o", repo: "r"))
        XCTAssertEqual(p("https://github.com/o/r/actions/runs/123456"), .run(owner: "o", repo: "r", runID: 123456))
        XCTAssertEqual(p("https://github.com/o/r/actions/runs/123456/job/99"), .run(owner: "o", repo: "r", runID: 123456))
        XCTAssertEqual(p("https://github.com/o/r/actions/runs/123/artifacts/777"), .artifact(owner: "o", repo: "r", artifactID: 777))
        XCTAssertEqual(p("https://github.com/o/r/suites/55/artifacts/888"), .artifact(owner: "o", repo: "r", artifactID: 888))
        XCTAssertEqual(p("https://api.github.com/repos/o/r/actions/artifacts/999/zip"), .artifact(owner: "o", repo: "r", artifactID: 999))
    }

    func testNameRules() {
        XCTAssertTrue(GitHubIPAFinder.isPhoneIPA("Yattee-2.0.0-iOS.ipa"))
        XCTAssertFalse(GitHubIPAFinder.isPhoneIPA("Yattee-2.0.0-tvOS.ipa"))
        XCTAssertFalse(GitHubIPAFinder.isPhoneIPA("YouTube++.ipa"))
        XCTAssertTrue(GitHubIPAFinder.isZipWithIPA("MyApp-iOS.zip"))
        XCTAssertTrue(GitHubIPAFinder.isZipWithIPA("app-unsigned-ipa.zip"))
        XCTAssertFalse(GitHubIPAFinder.isZipWithIPA("iSH.app.dSYM.zip"))
        XCTAssertFalse(GitHubIPAFinder.isZipWithIPA("MyApp-macOS.zip"))
        XCTAssertFalse(GitHubIPAFinder.isZipWithIPA("Source code.zip"))
        XCTAssertTrue(GitHubIPAFinder.isUsefulArtifact("WriteWise-ipa"))
        XCTAssertFalse(GitHubIPAFinder.isUsefulArtifact("ipa-build-logs"))
        XCTAssertFalse(GitHubIPAFinder.isUsefulArtifact("test-results"))
    }
}

final class GitHubIPAFinderTests: XCTestCase {
    let gh = "https://api.github.com"

    func finder(_ http: MockHTTP, token: String? = nil) -> (GitHubIPAFinder, LogBox) {
        let f = GitHubIPAFinder(http: http, token: token)
        let box = LogBox()
        f.onLog = { box.add($0) }
        return (f, box)
    }

    func release(_ tag: String, _ assets: [(String, Int)], pre: Bool = false) -> String {
        let a = assets.map { "{\"name\":\"\($0.0)\",\"size\":\($0.1),\"browser_download_url\":\"https://github.com/o/r/releases/download/\(tag)/\($0.0)\"}" }.joined(separator: ",")
        return "{\"tag_name\":\"\(tag)\",\"html_url\":\"https://github.com/o/r/releases/tag/\(tag)\",\"prerelease\":\(pre),\"draft\":false,\"published_at\":\"2026-11-01T00:00:00Z\",\"assets\":[\(a)]}"
    }

    func testLatestReleaseIPAIsPickedAutomatically() async {
        let http = MockHTTP()
        http.on("\(gh)/repos/o/r", 200, repoJSON("o", "r"))
        http.on("\(gh)/repos/o/r/releases?", 200, "[" + [release("v3-beta", [("App.ipa", 3_000_000)], pre: true),
                                                         release("v2", [("App.ipa", 2_000_000), ("App-tvOS.ipa", 1), ("App.app.dSYM.zip", 5)]),
                                                         release("v1", [("App.ipa", 1_000_000)])].joined(separator: ",") + "]")
        let (f, log) = finder(http)
        let r = await f.find(.repo(owner: "o", repo: "r", ref: nil))
        XCTAssertEqual(r.autoPick?.version, "v2", "the latest stable release comes first")
        XCTAssertEqual(r.autoPick?.sizeBytes, 2_000_000)
        XCTAssertEqual(r.files.map { $0.version ?? "" }, ["v2", "v3-beta (pre-release)", "v1"], "then the others, newest first")
        XCTAssertFalse(r.files.contains { $0.fileName.contains("tvOS") || $0.fileName.contains("dSYM") })
        XCTAssertTrue(log.lines.contains("Checking GitHub releases…"))
        XCTAssertTrue(log.lines.contains { $0.hasPrefix("Found App.ipa (2.0 MB) in v2") })
        XCTAssertFalse(http.requested("\(gh)/repos/o/r/git/trees"), "no need to scan files when a release has an IPA")
    }

    func testSeveralIPAsInOneReleaseAskTheUser() async {
        let http = MockHTTP()
        http.on("\(gh)/repos/o/r", 200, repoJSON("o", "r"))
        http.on("\(gh)/repos/o/r/releases?", 200, "[" + release("v2", [("App-Free.ipa", 1), ("App-Pro-sideload.ipa", 2)]) + "]")
        let (f, _) = finder(http)
        let r = await f.find(.releases(owner: "o", repo: "r"))
        XCTAssertNil(r.autoPick, "the picker is shown")
        XCTAssertEqual(r.files.count, 2)
    }

    func testZipAssetIsOfferedWhenThereIsNoIPA() async {
        let http = MockHTTP()
        http.on("\(gh)/repos/o/r", 200, repoJSON("o", "r"))
        http.on("\(gh)/repos/o/r/releases?", 200, "[" + release("v1", [("MyApp-iOS.zip", 900), ("MyApp-macOS.zip", 1), ("Source.zip", 2)]) + "]")
        let (f, _) = finder(http)
        let r = await f.find(.repo(owner: "o", repo: "r", ref: nil))
        XCTAssertEqual(r.files.map(\.fileName), ["MyApp-iOS.zip"])
        XCTAssertEqual(r.autoPick?.kind, .zip)
    }

    func testIPAFileCommittedToRepo() async {
        let http = MockHTTP()
        http.on("\(gh)/repos/o/r", 200, repoJSON("o", "r", branch: "master"))
        http.on("\(gh)/repos/o/r/releases?", 200, "[]")
        http.on("\(gh)/repos/o/r/git/trees/master", 200, #"{"tree":[{"path":"README.md","type":"blob"},{"path":"dist/My App.ipa","type":"blob","size":1234}],"truncated":false}"#)
        let (f, log) = finder(http)
        let r = await f.find(.repo(owner: "o", repo: "r", ref: nil))
        XCTAssertEqual(r.autoPick?.downloadURL.absoluteString, "https://github.com/o/r/raw/master/dist/My%20App.ipa")
        XCTAssertEqual(r.autoPick?.sizeBytes, 1234)
        XCTAssertEqual(r.autoPick?.source, .repoFile)
        XCTAssertTrue(log.lines.contains("Scanning the repo's files for .ipa…"))
    }

    func testActionsArtifactsNeedAToken() async {
        let http = MockHTTP()
        http.on("\(gh)/repos/o/r", 200, repoJSON("o", "r"))
        http.on("\(gh)/repos/o/r/releases?", 200, "[]")
        http.on("\(gh)/repos/o/r/git/trees/main", 200, treeJSON(["App.xcodeproj/project.pbxproj"]))
        http.on("\(gh)/repos/o/r/actions/runs?", 200, #"{"total_count":1,"workflow_runs":[{"id":42,"name":"build","display_title":"Build 1.0","html_url":"https://github.com/o/r/actions/runs/42"}]}"#)
        http.on("\(gh)/repos/o/r/actions/runs/42/artifacts", 200, #"{"total_count":2,"artifacts":[{"id":7,"name":"App-ipa","size_in_bytes":2900000,"expired":false,"created_at":"2026-12-01T00:00:00Z","workflow_run":{"id":42,"head_branch":"main"}},{"id":8,"name":"build-logs","size_in_bytes":10,"expired":false}]}"#)
        var (f, _) = finder(http)
        var r = await f.find(.repo(owner: "o", repo: "r", ref: nil))
        XCTAssertEqual(r.files.map(\.fileName), ["App-ipa.zip"], "logs are skipped")
        XCTAssertEqual(r.files.first?.downloadURL.absoluteString, "https://api.github.com/repos/o/r/actions/artifacts/7/zip")
        XCTAssertTrue(r.needsToken)
        XCTAssertNil(r.autoPick, "no auto download without a token")
        XCTAssertTrue(r.notes.contains(GitHubIPAFinder.tokenNote))

        (f, _) = finder(http, token: "github_pat_x")
        r = await f.find(.repo(owner: "o", repo: "r", ref: nil))
        XCTAssertFalse(r.needsToken)
        XCTAssertEqual(r.autoPick?.kind, .artifact)
        XCTAssertEqual(http.requests.last?.headers["Authorization"], "Bearer github_pat_x")
    }

    func testDirectAssetBlobAndArtifactLinks() async {
        let http = MockHTTP()
        let (f, _) = finder(http)
        let u = URL(string: "https://github.com/o/r/releases/download/v1/App.ipa")!
        var r = await f.find(GitHubLink.parse(u)!)
        XCTAssertEqual(r.autoPick?.downloadURL, u)
        XCTAssertTrue(http.requests.isEmpty, "a direct asset link needs no API calls")

        r = await f.find(GitHubLink.parse(URL(string: "https://github.com/o/r/blob/main/App.ipa")!)!)
        XCTAssertEqual(r.autoPick?.downloadURL.absoluteString, "https://github.com/o/r/raw/main/App.ipa")

        http.on("\(gh)/repos/o/r/actions/artifacts/9", 200, #"{"id":9,"name":"MyApp","size_in_bytes":100,"expired":true}"#)
        r = await f.find(.artifact(owner: "o", repo: "r", artifactID: 9))
        XCTAssertEqual(r.files.first?.expired, true)
        XCTAssertNil(r.autoPick)
        XCTAssertTrue(r.notes.contains { $0.contains("expired") })
    }

    func testCrackedRepoAndRateLimit() async {
        let http = MockHTTP()
        http.on("\(gh)/repos/bad/YT", 200, repoJSON("bad", "YT", desc: "YouTube++ tweaked IPA"))
        let (f, _) = finder(http)
        var r = await f.find(.repo(owner: "bad", repo: "YT", ref: nil))
        XCTAssertTrue(r.files.isEmpty)
        XCTAssertTrue(r.notes.contains { $0.contains("cracked or modified") })

        http.on("\(gh)/repos/o/r", 403, #"{"message":"API rate limit exceeded"}"#, headers: ["x-ratelimit-remaining": "0"])
        r = await f.find(.repo(owner: "o", repo: "r", ref: nil))
        XCTAssertTrue(r.rateLimited)
        XCTAssertTrue(r.notes.contains { $0.contains("token") })
    }

    func testMissingRepo() async {
        let (f, _) = finder(MockHTTP())
        let r = await f.find(.repo(owner: "x", repo: "gone", ref: nil))
        XCTAssertTrue(r.repoMissing)
    }
}

final class LogBox: @unchecked Sendable {
    private let l = NSLock()
    private var _lines: [String] = []
    var lines: [String] { l.lock(); defer { l.unlock() }; return _lines }
    func add(_ s: String) { l.lock(); _lines.append(s); l.unlock() }
}

// MARK: unzipping (ZIPFoundation, runs on Linux too)

final class IPAExtractorTests: XCTestCase {
    var dir: URL!
    let fm = FileManager.default

    override func setUp() {
        dir = fm.temporaryDirectory.appendingPathComponent("ext-\(UUID().uuidString)")
        try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? fm.removeItem(at: dir) }

    /// Makes a zip from a folder layout: ["Payload/A.app/Info.plist": "x"].
    func makeZip(_ name: String, _ files: [String: Data]) throws -> URL {
        let root = dir.appendingPathComponent("src-\(UUID().uuidString)")
        for (path, data) in files {
            let u = root.appendingPathComponent(path)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: u)
        }
        let out = dir.appendingPathComponent(name)
        try fm.zipItem(at: root, to: out, shouldKeepParent: false)
        return out
    }

    func testZipWithIPAInside() throws {
        let ipa = try makeZip("inner.ipa", ["Payload/Demo.app/Info.plist": Data("plist".utf8)])
        let zip = try makeZip("artifact.zip", ["Demo.ipa": try Data(contentsOf: ipa), "notes.txt": Data("hi".utf8)])
        let out = try IPAExtractor.extract(zip: zip, into: dir.appendingPathComponent("out"), baseName: "Demo")
        XCTAssertEqual(out.map(\.lastPathComponent), ["Demo.ipa"])
        XCTAssertTrue(IPAExtractor.isIPA(out[0]))
    }

    func testZipThatIsAlreadyAnIPA() throws {
        let zip = try makeZip("Payload.zip", ["Payload/Demo.app/Info.plist": Data("plist".utf8)])
        let out = try IPAExtractor.extract(zip: zip, into: dir.appendingPathComponent("out"), baseName: "Demo")
        XCTAssertEqual(out.map(\.lastPathComponent), ["Demo.ipa"])
        XCTAssertTrue(IPAExtractor.isIPA(out[0]))
    }

    func testBareAppFolderIsRepackedIntoAnIPA() throws {
        let zip = try makeZip("artifact.zip", ["build/Demo.app/Info.plist": Data("plist".utf8), "build/Demo.app/Demo": Data([1, 2, 3]),
                                               "build/Demo.app/PlugIns/Share.appex/Info.plist": Data("x".utf8)])
        let out = try IPAExtractor.extract(zip: zip, into: dir.appendingPathComponent("out"), baseName: "X")
        XCTAssertEqual(out.map(\.lastPathComponent), ["Demo.ipa"])
        XCTAssertTrue(IPAExtractor.isIPA(out[0]))
        let names = Set(try Archive(url: out[0], accessMode: .read).map(\.path))
        XCTAssertTrue(names.contains("Payload/Demo.app/Info.plist"))
        XCTAssertTrue(names.contains("Payload/Demo.app/PlugIns/Share.appex/Info.plist"))
    }

    func testNestedZipAndNoIPA() throws {
        let ipa = try makeZip("inner.ipa", ["Payload/Demo.app/Info.plist": Data("plist".utf8)])
        let inner = try makeZip("inner.zip", ["Demo.ipa": try Data(contentsOf: ipa)])
        let outer = try makeZip("outer.zip", ["inner.zip": try Data(contentsOf: inner)])
        XCTAssertEqual(try IPAExtractor.extract(zip: outer, into: dir.appendingPathComponent("o1"), baseName: "D").count, 1)

        let junk = try makeZip("junk.zip", ["readme.txt": Data("x".utf8)])
        XCTAssertThrowsError(try IPAExtractor.extract(zip: junk, into: dir.appendingPathComponent("o2"), baseName: "D"))

        let html = dir.appendingPathComponent("page.zip")
        try Data("<html>login</html>".utf8).write(to: html)
        XCTAssertFalse(IPAExtractor.isZip(html))
        XCTAssertThrowsError(try IPAExtractor.extract(zip: html, into: dir, baseName: "D"))
    }

    func testUniqueNames() throws {
        let a = dir.appendingPathComponent("App.ipa")
        try Data().write(to: a)
        XCTAssertEqual(IPAExtractor.unique(a).lastPathComponent, "App (2).ipa")
    }
}
