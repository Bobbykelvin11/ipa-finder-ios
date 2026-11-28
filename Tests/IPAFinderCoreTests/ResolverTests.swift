import XCTest
@testable import IPAFinderCore

final class ResolverTests: XCTestCase {
    let gh = "https://api.github.com"
    var http: MockHTTP!
    var resolver: Resolver!

    override func setUp() {
        http = MockHTTP()
        let src = AltSourceRef(name: "Mock Source", url: URL(string: "https://source.test/apps.json")!)
        http.on("https://source.test/apps.json", 200, """
        {"name":"Mock Source","apps":[{"name":"Delta","bundleIdentifier":"com.rileytestut.Delta","versions":[{"version":"2.0","downloadURL":"https://cdn.test/delta-2.0.ipa","size":100}]},
                                      {"name":"Other","bundleIdentifier":"x.other","downloadURL":"https://cdn.test/other.ipa"}]}
        """)
        http.on("\(gh)/search/repositories", 200, #"{"total_count":0,"items":[]}"#)
        http.on("https://itunes.apple.com/search", 200, #"{"resultCount":0,"results":[]}"#)
        resolver = Resolver(http: http, sources: [src])
    }

    func testGitHubRepoWithReleaseIPA() async {
        http.on("\(gh)/repos/ish-app/ish", 200, repoJSON("ish-app", "ish", branch: "master"))
        http.on("\(gh)/repos/ish-app/ish/releases?", 200, releasesJSON(["iSH.ipa", "iSH.zip"], tag: "builds/813"))
        http.on("\(gh)/repos/ish-app/ish/git/trees/master", 200, treeJSON(["iSH.xcodeproj/project.pbxproj", "app/AppDelegate.m"]))
        http.on("https://raw.githubusercontent.com/ish-app/ish/master/iSH.xcodeproj/project.pbxproj", 200, "SDKROOT = iphoneos;")
        let r = await resolver.resolve("https://github.com/ish-app/ish")
        XCTAssertEqual(r.title, "ish")
        XCTAssertEqual(r.candidates.map(\.fileName), ["iSH.ipa"])
        XCTAssertEqual(r.candidates.first?.trust, .official)
        XCTAssertEqual(r.buildOptions.first?.projectType, .xcodeProject)
        XCTAssertEqual(r.buildOptions.first?.projectPath, "iSH.xcodeproj")
        XCTAssertEqual(r.buildOptions.first?.ref, "master")
    }

    func testGitHubRepoWithoutIPAOffersBuild() async {
        http.on("\(gh)/repos/me/TodoApp", 200, repoJSON("me", "TodoApp"))
        http.on("\(gh)/repos/me/TodoApp/releases?", 200, "[]")
        http.on("\(gh)/repos/me/TodoApp/git/trees/main", 200, treeJSON(["TodoApp.xcodeproj/project.pbxproj", "TodoApp/ContentView.swift"]))
        http.on("https://raw.githubusercontent.com/me/TodoApp/main/TodoApp.xcodeproj/project.pbxproj", 200, "SDKROOT = iphoneos;")
        let r = await resolver.resolve("https://github.com/me/TodoApp")
        XCTAssertTrue(r.candidates.isEmpty)
        XCTAssertEqual(r.buildOptions.count, 1)
        XCTAssertTrue(r.notes.contains { $0.contains("Build IPA") })
        XCTAssertFalse(http.requested("\(gh)/search/repositories"), "no name search needed when the repo is buildable")
    }

    func testMacOnlyProjectIsNotBuildable() async {
        http.on("\(gh)/repos/me/MacTool", 200, repoJSON("me", "MacTool"))
        http.on("\(gh)/repos/me/MacTool/releases?", 200, "[]")
        http.on("\(gh)/repos/me/MacTool/git/trees/main", 200, treeJSON(["MacTool.xcodeproj/project.pbxproj"]))
        http.on("https://raw.githubusercontent.com/me/MacTool/main/MacTool.xcodeproj/project.pbxproj", 200, "SDKROOT = macosx;")
        let r = await resolver.resolve("https://github.com/me/MacTool")
        XCTAssertTrue(r.buildOptions.isEmpty)
        XCTAssertTrue(r.notes.contains { $0.contains("no iOS app source") })
    }

    func testSuspiciousRepoSkipped() async {
        http.on("\(gh)/repos/bad/Spotify", 200, repoJSON("bad", "Spotify", desc: "Spotify++ premium unlocked IPA"))
        let r = await resolver.resolve("https://github.com/bad/Spotify")
        XCTAssertTrue(r.candidates.isEmpty)
        XCTAssertTrue(r.notes.contains { $0.contains("modified or cracked") })
    }

    func testAppStoreFindsCuratedAndDeveloperGitHub() async {
        http.on("https://itunes.apple.com/lookup?id=1048524688", 200, #"{"resultCount":1,"results":[{"trackName":"Delta - Game Emulator","artistName":"Testut Tech","sellerUrl":"https://github.com/rileytestut/Delta","bundleId":"com.rileytestut.Delta","trackViewUrl":"https://apps.apple.com/us/app/delta/id1048524688","formattedPrice":"Free"}]}"#)
        http.on("\(gh)/repos/rileytestut/Delta", 200, repoJSON("rileytestut", "Delta"))
        http.on("\(gh)/repos/rileytestut/Delta/releases?", 200, releasesJSON(["Delta_1_6.ipa"], tag: "v1.6"))
        http.on("\(gh)/repos/rileytestut/Delta/git/trees/main", 200, treeJSON(["Delta.xcworkspace/contents.xcworkspacedata", "Delta.xcodeproj/project.pbxproj"]))
        let r = await resolver.resolve("https://apps.apple.com/us/app/delta-game-emulator/id1048524688")
        XCTAssertEqual(r.title, "Delta - Game Emulator")
        XCTAssertTrue(r.notes.first!.contains("encrypted"))
        XCTAssertEqual(r.candidates.map(\.fileName), ["Delta_1_6.ipa", "delta-2.0.ipa"])  // official first, then curated
        XCTAssertEqual(r.candidates.last?.trust, .curated)
        XCTAssertEqual(r.related.first?.kind, .appStore)
    }

    func testClosedAppStoreAppGetsOnlyExplanation() async {
        http.on("https://itunes.apple.com/lookup?id=310633997", 200, #"{"resultCount":1,"results":[{"trackName":"WhatsApp Messenger","artistName":"WhatsApp Inc.","sellerUrl":"http://www.whatsapp.com/","bundleId":"net.whatsapp.WhatsApp"}]}"#)
        http.on("http://www.whatsapp.com/", 200, "<html><title>WhatsApp</title></html>")
        // a look-alike repo without a licence that ships a (probably modded) IPA must be ignored
        http.on("\(gh)/search/repositories?q=WhatsApp", 200, "{\"items\":[\(repoJSON("someone", "WhatsApp", desc: "WhatsApp IPA", license: false))]}")
        http.on("\(gh)/repos/someone/WhatsApp/releases", 200, releasesJSON(["WhatsApp.ipa"]))
        let r = await resolver.resolve("https://apps.apple.com/us/app/whatsapp-messenger/id310633997")
        XCTAssertTrue(r.candidates.isEmpty)
        XCTAssertTrue(r.buildOptions.isEmpty)
        XCTAssertTrue(r.notes.contains { $0.contains("encrypted") })
        XCTAssertFalse(http.requested("\(gh)/repos/someone/WhatsApp/releases"))
    }

    func testPlayStoreNotOpenSource() async {
        http.on("https://play.google.com/store/apps/details?id=com.whatsapp", 200, "<title id=\"main-title\">WhatsApp - Apps on Google Play</title>")
        let r = await resolver.resolve("https://play.google.com/store/apps/details?id=com.whatsapp")
        XCTAssertEqual(r.title, "WhatsApp")
        XCTAssertTrue(r.notes.contains { $0.contains("can't be converted") })
        XCTAssertTrue(r.notes.contains { $0.contains("isn't open source") })
    }

    func testPlayStoreFlutterOnFDroid() async {
        http.on("https://gitlab.com/fdroid/fdroiddata/-/raw/master/metadata/com.example.flut.yml", 200, "AutoName: Flut\nSourceCode: https://github.com/dev/flut\n")
        http.on("\(gh)/repos/dev/flut", 200, repoJSON("dev", "flut", language: "Dart"))
        http.on("\(gh)/repos/dev/flut/releases?", 200, "[]")
        http.on("\(gh)/repos/dev/flut/git/trees/main", 200, treeJSON(["pubspec.yaml", "lib/main.dart", "ios/Runner.xcodeproj/project.pbxproj", "android/app/build.gradle"]))
        let r = await resolver.resolve("https://play.google.com/store/apps/details?id=com.example.flut")
        XCTAssertEqual(r.title, "Flut")
        XCTAssertEqual(r.buildOptions.first?.projectType, .flutter)
        XCTAssertTrue(r.notes.contains { $0.contains("Good news") })
    }

    func testPlayStoreNativeAndroid() async {
        http.on("https://gitlab.com/fdroid/fdroiddata/-/raw/master/metadata/org.native.app.yml", 200, "AutoName: Native\nSourceCode: https://github.com/dev/native\n")
        http.on("\(gh)/repos/dev/native", 200, repoJSON("dev", "native", language: "Kotlin"))
        http.on("\(gh)/repos/dev/native/releases?", 200, "[]")
        http.on("\(gh)/repos/dev/native/git/trees/main", 200, treeJSON(["app/build.gradle", "app/src/main/java/Main.kt"]))
        let r = await resolver.resolve("https://play.google.com/store/apps/details?id=org.native.app")
        XCTAssertTrue(r.buildOptions.isEmpty)
        XCTAssertTrue(r.notes.contains { $0.contains("native Android") })
    }

    func testWebsiteWithIPALinkAndBlockedMirror() async {
        http.on("https://notely.app/download", 200, fixture("app_site.html"))
        http.on("\(gh)/repos/notely/notely-ios", 404, "{}")
        http.on("https://notely.app/altstore.json", 404, "")
        let r = await resolver.resolve("https://notely.app/download")
        XCTAssertEqual(r.title, "Notely & Friends")
        XCTAssertEqual(r.candidates.map(\.downloadURL.absoluteString), ["https://notely.app/downloads/Notely-2.1.ipa"])
        XCTAssertEqual(r.candidates.first?.source, .webpage)
        XCTAssertFalse(http.requested("https://iosgods.com"))
    }

    func testAltSourceLink() async {
        let r = await resolver.resolve("altstore://source?url=https://source.test/apps.json")
        XCTAssertEqual(r.title, "Mock Source")
        XCTAssertEqual(r.candidates.count, 2)
        XCTAssertEqual(r.candidates.first?.version, "2.0")
    }

    func testBlockedSite() async {
        let r = await resolver.resolve("https://iosgods.com/repo/app/spotify")
        XCTAssertEqual(r.title, "Site not supported")
        XCTAssertTrue(http.requests.isEmpty)
    }

    func testRateLimitNote() async {
        http.on("\(gh)/search/repositories", 403, #"{"message":"API rate limit exceeded"}"#, headers: ["x-ratelimit-remaining": "0"])
        let r = await resolver.resolve("Delta")
        XCTAssertEqual(r.candidates.first?.fileName, "delta-2.0.ipa")
        XCTAssertTrue(r.notes.contains { $0.contains("token") })
    }

    func testDirectIPA() async {
        let r = await resolver.resolve("https://github.com/o/r/releases/download/v1/My%20App.ipa")
        XCTAssertEqual(r.candidates.count, 1)
        XCTAssertEqual(r.title, "My App")
        XCTAssertTrue(http.requests.isEmpty)
    }
}
