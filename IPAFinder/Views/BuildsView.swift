import SwiftUI

struct BuildsView: View {
    @EnvironmentObject var builds: BuildManager
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if builds.jobs.isEmpty {
                        Card {
                            Label("No builds yet", systemImage: "hammer").font(.headline)
                            Text("When a repo has iOS source code but no IPA, tap Build IPA on the result. Your free IPA Factory on GitHub compiles it and the IPA shows up here.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            if !model.hasToken {
                                Button("Set up building (one time)") { model.tab = .settings }.buttonStyle(SecondaryButtonStyle())
                            }
                        }
                    }
                    ForEach(builds.jobs) { job in BuildJobCard(job: job) }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Builds")
            .refreshable { await builds.pollOnce() }
        }
    }
}

struct BuildJobCard: View {
    @EnvironmentObject var builds: BuildManager
    @Environment(\.openURL) private var openURL
    let job: BuildJob

    var body: some View {
        Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(job.title).font(.headline)
                    Text(job.option.repoURL.absoluteString.replacingOccurrences(of: "https://", with: ""))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    (Text("Started ") + Text(job.started, style: .relative) + Text(" ago"))
                        .font(.caption2).foregroundColor(.secondary)
                }
                Spacer()
                statusPill
            }
            if job.succeeded, let ipa = job.ipa {
                if let s = ipa.sizeBytes { Text("Unsigned IPA · \(s.fileSize)").font(.caption).foregroundStyle(.secondary) }
                CandidateActions(candidate: ipa)
            } else if let e = job.error {
                Text(e).font(.subheadline).foregroundStyle(.red)
                Text("Common reasons: the app needs private keys/config files, a different Xcode, or the repo has several apps (set the scheme in Advanced and try again).")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    if let u = job.runURL { Button { openURL(u) } label: { Label("Build log", systemImage: "doc.text.magnifyingglass") }.buttonStyle(SecondaryButtonStyle()) }
                    Button(role: .destructive) { builds.remove(job.id) } label: { Label("Remove", systemImage: "trash") }.buttonStyle(SecondaryButtonStyle())
                }
            } else {
                ProgressView(value: job.fraction).tint(Theme.green)
                HStack {
                    Text(job.current).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    Text("\(Int(job.fraction * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if let u = job.runURL {
                    Button { openURL(u) } label: { Label("Watch live on GitHub", systemImage: "safari") }.buttonStyle(SecondaryButtonStyle())
                }
            }
        }
        .contextMenu {
            if let u = job.runURL { Button { openURL(u) } label: { Label("Open build log", systemImage: "safari") } }
            Button(role: .destructive) { builds.remove(job.id) } label: { Label("Remove", systemImage: "trash") }
        }
    }

    @ViewBuilder var statusPill: some View {
        if job.succeeded { Pill(text: "READY") }
        else if job.error != nil { Pill(text: "FAILED", color: .red) }
        else { Pill(text: job.status == "queued" || job.runID == nil ? "QUEUED" : "BUILDING", color: .orange) }
    }
}
