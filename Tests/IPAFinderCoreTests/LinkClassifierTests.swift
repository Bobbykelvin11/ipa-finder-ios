import XCTest
@testable import IPAFinderCore

final class LinkClassifierTests: XCTestCase {
    func k(_ s: String) -> LinkKind? { LinkClassifier.classify(text: s) }

    func testGitHubRepo() {
        XCTAssertEqual(k("https://github.com/ish-app/ish"), .github(owner: "ish-app", repo: "ish", tag: nil))
        XCTAssertEqual(k("https://github.com/ish-app/ish.git"), .github(owner: "ish-app", repo: "ish", tag: nil))
        XCTAssertEqual(k("https://github.com/ish-app/ish/tree/master/app"), .github(owner: "ish-app", repo: "ish", tag: nil))
        XCTAssertEqual(k("github.com/rileytestut/Delta"), .github(owner: "rileytestut", repo: "Delta", tag: nil))
        XCTAssertEqual(k("https://www.github.com/a/b"), .github(owner: "a", repo: "b", tag: nil))
    }

    func testGitHubReleaseTagAndAsset() {
        XCTAssertEqual(k("https://github.com/o/r/releases/tag/v1.2"), .github(owner: "o", repo: "r", tag: "v1.2"))
        let dl = "https://github.com/o/r/releases/download/v1.2/App.ipa"
        XCTAssertEqual(k(dl), .directIPA(URL(string: dl)!))
    }

    func testGitHubReservedPaths() {
        if case .github = k("https://github.com/topics/ios")! { XCTFail("topics is not a repo") }
        XCTAssertEqual(k("https://github.com/rileytestut"), .search("rileytestut"))
    }

    func testAppStore() {
        XCTAssertEqual(k("https://apps.apple.com/gb/app/delta-game-emulator/id1048524688"), .appStore(id: "1048524688", country: "gb"))
        XCTAssertEqual(k("https://apps.apple.com/app/id1048524688"), .appStore(id: "1048524688", country: "us"))
        XCTAssertEqual(k("itms-apps://itunes.apple.com/app/id284882215"), .appStore(id: "284882215", country: "us"))
    }

    func testPlayAndFDroid() {
        XCTAssertEqual(k("https://play.google.com/store/apps/details?id=org.schabi.newpipe&hl=en"), .playStore(package: "org.schabi.newpipe"))
        XCTAssertEqual(k("market://details?id=com.example.app"), .playStore(package: "com.example.app"))
        XCTAssertEqual(k("https://f-droid.org/en/packages/org.schabi.newpipe/"), .fdroid(package: "org.schabi.newpipe"))
    }

    func testAltStoreSchemes() {
        XCTAssertEqual(k("altstore://source?url=https://apps.sidestore.io"), .altSource(URL(string: "https://apps.sidestore.io")!))
        XCTAssertEqual(k("sidestore://install?url=https://x.com/a.ipa"), .directIPA(URL(string: "https://x.com/a.ipa")!))
    }

    func testDirectIPAAndWeb() {
        XCTAssertEqual(k("https://cdn.example.com/files/My%20App.ipa"), .directIPA(URL(string: "https://cdn.example.com/files/My%20App.ipa")!))
        XCTAssertEqual(k("https://getutm.app"), .web(URL(string: "https://getutm.app")!))
        XCTAssertEqual(k("getutm.app"), .web(URL(string: "https://getutm.app")!))
    }

    func testSharedTextAndSearch() {
        XCTAssertEqual(k("Check out Delta! https://github.com/rileytestut/Delta)."), .github(owner: "rileytestut", repo: "Delta", tag: nil))
        XCTAssertEqual(k("Look: \u{201C}https://apps.apple.com/app/id1048524688\u{201D}"), .appStore(id: "1048524688", country: "us"))
        XCTAssertEqual(k("  Delta emulator "), .search("Delta emulator"))
        XCTAssertNil(k("   "))
    }

    func testBlockedSites() {
        XCTAssertEqual(k("https://iosgods.com/repo/app/123"), .blocked(host: "iosgods.com"))
        XCTAssertEqual(k("https://www.appdb.to/details/abc"), .blocked(host: "appdb.to"))
        XCTAssertEqual(k("https://ipa.cypwn.xyz/cypwn.json"), .blocked(host: "ipa.cypwn.xyz"))
    }

    func testSearchTermAndNames() {
        XCTAssertEqual(LinkClassifier.searchTerm(fromTitle: "WhatsApp - Apps on Google Play"), "WhatsApp")
        XCTAssertEqual(LinkClassifier.searchTerm(fromTitle: "Delta - Game Emulator"), "Delta")
        XCTAssertEqual(LinkClassifier.searchTerm(fromTitle: "Spotify: Music and Podcasts"), "Spotify")
        XCTAssertEqual(LinkClassifier.searchTerm(fromTitle: "UTM | Virtual machines for Mac"), "UTM")
        XCTAssertTrue(LinkClassifier.namesMatch("Delta (Beta)", "delta"))
        XCTAssertTrue(LinkClassifier.namesMatch("iSH", "ish"))
        XCTAssertFalse(LinkClassifier.namesMatch("Deltachat", "UTM"))
    }
}

final class BlocklistTests: XCTestCase {
    func testWords() {
        XCTAssertTrue(Blocklist.isSuspicious("Spotify++ premium unlocked"))
        XCTAssertTrue(Blocklist.isSuspicious("YouTube cracked IPA"))
        XCTAssertTrue(Blocklist.isSuspicious("YTLitePlus"))
        XCTAssertTrue(Blocklist.isSuspicious("Decrypted IPAs"))
        XCTAssertFalse(Blocklist.isSuspicious("Delta – game emulator"))
        XCTAssertFalse(Blocklist.isSuspicious("Modular note-taking app"))
        XCTAssertFalse(Blocklist.isSuspicious(nil))
    }
    func testHosts() {
        XCTAssertTrue(Blocklist.isBlocked(host: "cdn.iosgods.com"))
        XCTAssertFalse(Blocklist.isBlocked(host: "github.com"))
        XCTAssertFalse(Blocklist.isBlocked(host: "notiosgods.com"))
    }
}
