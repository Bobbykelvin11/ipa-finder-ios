import XCTest
@testable import IPAFinderCore

final class ParserTests: XCTestCase {
    func testReleaseCandidates() throws {
        let json = """
        [{"tag_name":"v2.0","html_url":"https://github.com/o/r/releases/tag/v2.0","draft":false,"prerelease":true,"published_at":"2026-11-01T00:00:00Z",
          "assets":[{"name":"App-2.0.ipa","size":5000,"browser_download_url":"https://github.com/o/r/releases/download/v2.0/App-2.0.ipa"},
                    {"name":"App-2.0.apk","size":5000,"browser_download_url":"https://github.com/o/r/releases/download/v2.0/App-2.0.apk"},
                    {"name":"App-visionOS.ipa","size":5000,"browser_download_url":"https://github.com/o/r/releases/download/v2.0/App-visionOS.ipa"},
                    {"name":"App++-cracked.ipa","size":5000,"browser_download_url":"https://github.com/o/r/releases/download/v2.0/App++-cracked.ipa"}]},
         {"tag_name":"v3.0-draft","draft":true,"assets":[{"name":"Draft.ipa","browser_download_url":"https://github.com/o/r/releases/download/x/Draft.ipa"}]},
         {"tag_name":"v1.0","draft":false,"assets":[{"name":"App-1.0.ipa","size":4000,"browser_download_url":"https://github.com/o/r/releases/download/v1.0/App-1.0.ipa"}]}]
        """
        let rels = try GitHubParse.releases(Data(json.utf8))
        let c = GitHubParse.ipaCandidates(from: rels, repo: "o/r", appName: "App", trust: .official)
        XCTAssertEqual(c.map(\.fileName), ["App-2.0.ipa", "App-1.0.ipa"])
        XCTAssertEqual(c[0].version, "v2.0 (pre-release)")
        XCTAssertEqual(c[0].sizeBytes, 5000)
        XCTAssertEqual(c[0].published, "2026-11-01")
        XCTAssertEqual(c[0].source, .githubRelease)
    }

    func testITunes() throws {
        let json = #"{"resultCount":1,"results":[{"trackId":1048524688,"trackName":"Delta - Game Emulator","artistName":"Testut Tech","sellerUrl":"https://github.com/rileytestut/Delta","bundleId":"com.rileytestut.Delta","trackViewUrl":"https://apps.apple.com/us/app/delta/id1048524688","formattedPrice":"Free","primaryGenreName":"Entertainment"}]}"#
        let a = try ITunesParse.apps(Data(json.utf8))
        XCTAssertEqual(a.first?.trackName, "Delta - Game Emulator")
        XCTAssertEqual(a.first?.bundleId, "com.rileytestut.Delta")
    }

    func testFDroidMeta() {
        let yml = """
        Categories:
          - Internet
        License: GPL-3.0-or-later
        WebSite: https://newpipe.net
        SourceCode: https://github.com/TeamNewPipe/NewPipe
        AutoName: NewPipe

        RepoType: git
        Repo: https://github.com/TeamNewPipe/NewPipe.git
        Builds:
          - versionName: '0.3'
            commit: v0.3
        """
        let m = FDroidParse.meta(yml)
        XCTAssertEqual(m.name, "NewPipe")
        XCTAssertEqual(m.sourceCode?.absoluteString, "https://github.com/TeamNewPipe/NewPipe")
        XCTAssertEqual(m.license, "GPL-3.0-or-later")
        XCTAssertEqual(FDroidParse.githubRepo(m.repo)?.0, "TeamNewPipe")
        XCTAssertEqual(FDroidParse.githubRepo(m.repo)?.1, "NewPipe")
    }

    func testAltSourceBothFormats() {
        let json = """
        {"name":"Test Source","apps":[
          {"name":"Classic","bundleIdentifier":"a.classic","version":"1.0","downloadURL":"https://x.io/classic.ipa","size":10},
          {"name":"Modern","bundleIdentifier":"a.modern","developerName":"Dev","iconURL":"https://x.io/i.png",
           "versions":[{"version":"2.1","downloadURL":"https://x.io/modern-2.1.ipa","size":20},{"version":"2.0","downloadURL":"https://x.io/m-2.0.ipa"}]},
          {"name":"Patreon only","downloadURL":"https://www.patreon.com/file?h=1"},
          {"name":"YouTube++","downloadURL":"https://x.io/yt.ipa"},
          {"name":"Mirror","downloadURL":"https://cdn.iosgods.com/a.ipa"}
        ]}
        """
        let s = AltSourceParse.source(Data(json.utf8))
        XCTAssertEqual(s?.name, "Test Source")
        XCTAssertEqual(s?.apps.map(\.name), ["Classic", "Modern"])
        XCTAssertEqual(s?.apps[1].version, "2.1")
        XCTAssertEqual(s?.apps[1].size, 20)
        XCTAssertNil(AltSourceParse.source(Data("<html>".utf8)))
    }

    func testHTMLPage() {
        let p = HTMLParse.page(fixture("app_site.html"), base: URL(string: "https://notely.app/download")!)
        XCTAssertEqual(p.title, "Notely & Friends – Notes for iPhone")
        XCTAssertEqual(p.ipaLinks.map(\.absoluteString), ["https://notely.app/downloads/Notely-2.1.ipa"])
        XCTAssertEqual(p.githubRepos, [RepoRef("notely", "notely-ios")])
        XCTAssertEqual(p.appStoreIDs, ["123456789"])
        XCTAssertEqual(p.altSources.map(\.absoluteString), ["https://notely.app/altstore.json"])
        XCTAssertEqual(LinkClassifier.searchTerm(fromTitle: p.title!), "Notely & Friends")
    }
}

final class ProjectDetectorTests: XCTestCase {
    func types(_ p: [String]) -> [ProjectType] { ProjectDetector.detect(paths: p).map(\.type) }

    func testFlutter() {
        let d = ProjectDetector.detect(paths: ["pubspec.yaml", "lib/main.dart", "ios/Runner.xcodeproj/project.pbxproj", "ios/Runner.xcworkspace/contents.xcworkspacedata", "ios/Podfile", "android/build.gradle"])
        XCTAssertEqual(d.map(\.type), [.flutter])
        XCTAssertEqual(d.first?.path, "")
    }

    func testFlutterWithoutIOSAndLibrary() {
        XCTAssertEqual(types(["pubspec.yaml", "lib/main.dart", "android/app/build.gradle"]), [.flutterNoIOS])
        XCTAssertEqual(types(["pubspec.yaml", "lib/src/widget.dart"]), [])  // a package, not an app
    }

    func testReactNative() {
        let d = ProjectDetector.detect(paths: ["package.json", "index.js", "app.json", "ios/MyApp.xcodeproj/project.pbxproj", "ios/MyApp.xcworkspace/contents.xcworkspacedata", "ios/Podfile", "node_modules/foo/ios/Foo.xcodeproj/project.pbxproj"])
        XCTAssertEqual(d.map(\.type), [.reactNative])
    }

    func testExpoCandidate() {
        XCTAssertEqual(types(["package.json", "app.json", "babel.config.js", "App.tsx"]), [.expo])
        XCTAssertEqual(types(["package.json", "src/index.ts"]), [])
    }

    func testXcodeGenBeatsCommittedProject() {
        let d = ProjectDetector.detect(paths: ["project.yml", "App/App.swift", "App.xcodeproj/project.pbxproj"])
        XCTAssertEqual(d.map(\.type), [.xcodegen])
    }

    func testWorkspaceAndPods() {
        let d = ProjectDetector.detect(paths: ["App.xcodeproj/project.pbxproj", "App.xcodeproj/project.xcworkspace/contents.xcworkspacedata",
                                               "App.xcworkspace/contents.xcworkspacedata", "Podfile", "Pods/Pods.xcodeproj/project.pbxproj", "App/AppDelegate.swift"])
        XCTAssertEqual(d.map(\.type), [.xcodeWorkspace])
        XCTAssertEqual(d.first?.path, "App.xcworkspace")
    }

    func testPlainProjectAndSubfolder() {
        let d = ProjectDetector.detect(paths: ["README.md", "iosApp/iosApp.xcodeproj/project.pbxproj", "iosApp/iosApp/ContentView.swift", "Example/Demo.xcodeproj/project.pbxproj"])
        XCTAssertEqual(d.map(\.path), ["iosApp/iosApp.xcodeproj"])
    }

    func testSwiftPlaygroundsApp() {
        XCTAssertEqual(types(["MyApp.swiftpm/Package.swift", "MyApp.swiftpm/ContentView.swift"]), [.swiftPlaygroundsApp])
        XCTAssertEqual(types(["Package.swift", "Sources/Lib/Lib.swift"]), [])   // a library
    }

    func testPbxprojPlatform() {
        XCTAssertEqual(ProjectDetector.pbxprojSupportsIOS("SDKROOT = iphoneos;"), true)
        XCTAssertEqual(ProjectDetector.pbxprojSupportsIOS("SUPPORTED_PLATFORMS = \"iphoneos iphonesimulator macosx\";"), true)
        XCTAssertEqual(ProjectDetector.pbxprojSupportsIOS("SDKROOT = macosx;"), false)
        XCTAssertNil(ProjectDetector.pbxprojSupportsIOS("objects = {};"))
    }

    func testPackageJSON() {
        let rn = ProjectDetector.packageJSONKind(Data(#"{"dependencies":{"react-native":"0.76.0","react":"18"}}"#.utf8))
        XCTAssertTrue(rn.reactNative); XCTAssertFalse(rn.expo)
        let ex = ProjectDetector.packageJSONKind(Data(#"{"dependencies":{"expo":"~52.0.0"}}"#.utf8))
        XCTAssertTrue(ex.expo)
    }
}
