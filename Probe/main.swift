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
