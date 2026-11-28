import XCTest
@testable import IPAFinderCore

final class FactoryTests: XCTestCase {
    let http = MockHTTP()

    func testDispatchRequest() throws {
        let f = FactoryClient(config: FactoryConfig(), http: http, token: " github_pat_ABC ")
        let opt = BuildOption(repoURL: URL(string: "https://github.com/a/b")!, displayName: "b", ref: "main", projectType: .xcodeProject, projectPath: "iosApp/iosApp.xcodeproj")
        let r = try f.dispatchRequest(option: opt, buildID: "abc123", scheme: "  ")
        XCTAssertEqual(r.method, "POST")
        XCTAssertEqual(r.url.absoluteString, "https://api.github.com/repos/Bobbykelvin11/ipa-factory/actions/workflows/build-ipa.yml/dispatches")
        XCTAssertEqual(r.headers["Authorization"], "Bearer github_pat_ABC")
        let body = try JSONSerialization.jsonObject(with: r.body!) as! [String: Any]
        XCTAssertEqual(body["ref"] as? String, "main")
        let inputs = body["inputs"] as! [String: String]
        XCTAssertEqual(inputs, ["repo_url": "https://github.com/a/b", "build_id": "abc123", "ref": "main",
                                "project_path": "iosApp/iosApp.xcodeproj", "project_type": "xcodeProject"])
    }

    func testStartWithoutTokenFails() async {
        let f = FactoryClient(config: FactoryConfig(), http: http, token: nil)
        do {
            try await f.start(option: BuildOption(repoURL: URL(string: "https://github.com/a/b")!, displayName: "b"), buildID: "x", scheme: nil)
            XCTFail("should throw")
        } catch { XCTAssertTrue(error.localizedDescription.contains("token")) }
    }

    func testDispatch404Message() async {
        http.on("https://api.github.com/repos/Bobbykelvin11/ipa-factory/actions/workflows/build-ipa.yml/dispatches", 404, #"{"message":"Not Found"}"#)
        let f = FactoryClient(config: FactoryConfig(), http: http, token: "t")
        do {
            try await f.start(option: BuildOption(repoURL: URL(string: "https://github.com/a/b")!, displayName: "b"), buildID: "x", scheme: nil)
            XCTFail("should throw")
        } catch { XCTAssertTrue(error.localizedDescription.contains("404")) }
    }

    func testMatchRunAndProgress() {
        let runs = """
        {"workflow_runs":[{"id":1,"display_title":"IPA build zzz · https://github.com/x/y","status":"completed","conclusion":"success"},
                          {"id":2,"display_title":"IPA build abc123 · https://github.com/a/b","status":"in_progress","conclusion":null,"html_url":"https://github.com/Bobbykelvin11/ipa-factory/actions/runs/2"}]}
        """
        let run = FactoryClient.matchRun(Data(runs.utf8), buildID: "abc123")
        XCTAssertEqual(run?.id, 2)
        XCTAssertEqual(run?.status, "in_progress")
        XCTAssertFalse(run!.isDone)
        XCTAssertNil(FactoryClient.matchRun(Data(runs.utf8), buildID: "nope"))

        let jobs = """
        {"jobs":[{"steps":[{"name":"Set up job","status":"completed","conclusion":"success"},
                           {"name":"Clone app","status":"completed","conclusion":"success"},
                           {"name":"Build iOS app (unsigned)","status":"in_progress","conclusion":null},
                           {"name":"Package IPA","status":"queued","conclusion":null}]}]}
        """
        let steps = FactoryClient.parseSteps(Data(jobs.utf8))
        XCTAssertEqual(steps.count, 4)
        let p = FactoryClient.progress(steps: steps, run: run)
        XCTAssertEqual(p.current, "Build iOS app (unsigned)")
        XCTAssertGreaterThanOrEqual(p.fraction, 0.5)
        XCTAssertNil(p.failedStep)

        var failed = run!; failed.status = "completed"; failed.conclusion = "failure"
        let failedSteps = [FactoryStep(name: "Clone app", status: "completed", conclusion: "success"),
                           FactoryStep(name: "Build iOS app (unsigned)", status: "completed", conclusion: "failure")]
        let fp = FactoryClient.progress(steps: failedSteps, run: failed)
        XCTAssertEqual(fp.failedStep, "Build iOS app (unsigned)")
        XCTAssertEqual(fp.fraction, 1)
        XCTAssertEqual(FactoryClient.progress(steps: [], run: nil).current, "Waiting for a free Mac…")
    }

    func testBuiltIPA() async throws {
        http.on("https://api.github.com/repos/Bobbykelvin11/ipa-factory/releases/tags/build-abc123", 200, """
        {"tag_name":"build-abc123","html_url":"https://github.com/Bobbykelvin11/ipa-factory/releases/tag/build-abc123","assets":[
          {"name":"build-log.txt","size":10,"browser_download_url":"https://github.com/Bobbykelvin11/ipa-factory/releases/download/build-abc123/build-log.txt"},
          {"name":"b-abc123.ipa","size":2000000,"browser_download_url":"https://github.com/Bobbykelvin11/ipa-factory/releases/download/build-abc123/b-abc123.ipa"}]}
        """)
        let f = FactoryClient(config: FactoryConfig(), http: http, token: "t")
        let c = try await f.builtIPA(buildID: "abc123", name: "b")
        XCTAssertEqual(c?.fileName, "b-abc123.ipa")
        XCTAssertEqual(c?.source, .factoryBuild)
        XCTAssertEqual(FactoryClient.releaseTag(for: "abc123"), "build-abc123")
        XCTAssertEqual(FactoryClient.newBuildID().count, 10)
    }
}
