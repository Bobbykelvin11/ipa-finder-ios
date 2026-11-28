import Foundation
import IPAFinderCore

// Live smoke test: swift run ipafinder-probe <link or app name> ...
// Set GITHUB_TOKEN to avoid GitHub's 60 requests/hour limit.
let args = Array(CommandLine.arguments.dropFirst())
let token = ProcessInfo.processInfo.environment["GITHUB_TOKEN"]
let resolver = Resolver(http: URLSessionHTTPClient(), githubToken: token)
resolver.onStep = { FileHandle.standardError.write(("  … " + $0 + "\n").data(using: .utf8)!) }

let sem = DispatchSemaphore(value: 0)
Task {
    // swift run ipafinder-probe --factory <build_id>   (checks run lookup, steps and the release IPA like the app does)
    if args.first == "--factory", args.count > 1 {
        let f = FactoryClient(config: FactoryConfig(), http: URLSessionHTTPClient(), token: token)
        do {
            let run = try await f.findRun(buildID: args[1])
            print("run:", run.map { "\($0.id) \($0.status) \($0.conclusion ?? "-") \($0.htmlURL?.absoluteString ?? "")" } ?? "not found")
            if let run {
                let steps = try await f.steps(runID: run.id)
                let p = FactoryClient.progress(steps: steps, run: run)
                print("steps: \(steps.count) progress: \(Int(p.fraction * 100))% current: \(p.current) failed: \(p.failedStep ?? "-")")
            }
            if let ipa = try await f.builtIPA(buildID: args[1], name: "probe") {
                print("ipa: \(ipa.fileName) \(ipa.sizeBytes ?? 0) bytes \(ipa.downloadURL)")
            } else { print("ipa: none") }
        } catch { print("error:", error.localizedDescription) }
        sem.signal(); return
    }
    for a in args {
        let r = await resolver.resolve(a)
        print("==== \(a)")
        print("kind: \(r.kind.label) | title: \(r.title) | \(r.subtitle ?? "")")
        for n in r.notes { print("  note: \(n)") }
        for c in r.candidates.prefix(8) { print("  IPA [\(c.trust.rawValue)] \(c.name) \(c.version ?? "") \(c.fileName) \(c.sizeBytes.map { "\($0 / 1_000_000) MB" } ?? "") <- \(c.sourceLabel)\n      \(c.downloadURL)") }
        for b in r.buildOptions { print("  BUILD \(b.repoURL) ref=\(b.ref ?? "-") type=\(b.projectType?.rawValue ?? "auto") path=\(b.projectPath ?? "-")") }
        for l in r.related.prefix(8) { print("  link [\(l.kind.rawValue)] \(l.title) – \(l.subtitle ?? "")") }
    }
    sem.signal()
}
sem.wait()
