import SwiftUI

struct ResultView: View {
    @EnvironmentObject var model: AppModel
    let result: ResolveResult

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Card {
                HStack(spacing: 12) {
                    AppIconView(url: result.iconURL, systemName: icon, size: 58)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(result.title).font(.title3.weight(.bold)).lineLimit(2)
                        if let s = result.subtitle, !s.isEmpty { Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                        Pill(text: result.kind.label)
                    }
                }
            }

            if !result.notes.isEmpty {
                Card {
                    ForEach(result.notes, id: \.self) { n in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: n.hasPrefix("Good news") ? "checkmark.seal.fill" : "info.circle.fill")
                                .foregroundStyle(n.hasPrefix("Good news") ? Theme.green : .orange)
                            Text(n).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if !result.candidates.isEmpty {
                SectionTitle("IPA files", count: result.candidates.count)
                ForEach(result.candidates) { c in CandidateCard(candidate: c) }
            }

            if !result.buildOptions.isEmpty {
                SectionTitle("Build from source", count: result.buildOptions.count)
                ForEach(result.buildOptions) { b in BuildOptionCard(option: b) }
            }

            if !result.related.isEmpty {
                SectionTitle("More options", count: result.related.count)
                Card {
                    ForEach(Array(result.related.enumerated()), id: \.element.id) { i, l in
                        if i > 0 { Divider() }
                        RelatedRow(link: l)
                    }
                }
            }
        }
    }

    var icon: String {
        switch result.kind {
        case .appStore: return "applelogo"
        case .playStore, .fdroid: return "play.fill"
        case .github: return "chevron.left.forwardslash.chevron.right"
        case .blocked: return "hand.raised.fill"
        default: return "shippingbox.fill"
        }
    }
}

struct SectionTitle: View {
    var title: String; var count: Int
    init(_ t: String, count: Int) { title = t; self.count = count }
    var body: some View {
        HStack {
            Text(title.uppercased()).font(.caption.weight(.bold)).foregroundStyle(.secondary)
            Text("\(count)").font(.caption2.weight(.bold)).foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 1).background(Theme.green, in: Capsule())
        }.padding(.leading, 4).padding(.top, 4)
    }
}

struct CandidateCard: View {
    let candidate: IPACandidate
    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                AppIconView(url: candidate.iconURL, systemName: "shippingbox.fill", size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(candidate.name).font(.headline).lineLimit(1)
                        if let v = candidate.version { Text(v).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Text(candidate.fileName.removingPercentEncoding ?? candidate.fileName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    HStack(spacing: 6) {
                        Pill(text: candidate.trust.label, color: candidate.trust == .unofficial ? .orange : Theme.green)
                        if let s = candidate.sizeBytes, s > 0 { Text(s.fileSize).font(.caption2).foregroundStyle(.secondary) }
                        if let p = candidate.published { Text(p).font(.caption2).foregroundStyle(.secondary) }
                    }
                    Text(candidate.sourceLabel).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            CandidateActions(candidate: candidate)
        }
    }
}

/// Download inside the app (with live progress), then Open in… / Save to Files. Pages open in the in-app browser.
struct CandidateActions: View {
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var model: AppModel
    @Environment(\.openURL) private var openURL
    let candidate: IPACandidate
    @State private var tokenSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let item = downloads.item(for: candidate), item.state != .cancelled || item.resumable {
                DownloadStatusView(item: item)
            } else {
                HStack(spacing: 8) {
                    Button {
                        if candidate.needsToken && !model.hasToken { tokenSheet = true } else { downloads.start(candidate) }
                    } label: { Label(candidate.kind == .ipa ? "Download IPA" : "Download & unzip", systemImage: "arrow.down.circle.fill") }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(candidate.expired == true)
                    if let page = candidate.pageURL {
                        Button { openURL(page) } label: { Image(systemName: "doc.text.magnifyingglass") }
                            .buttonStyle(SecondaryButtonStyle()).frame(width: 54)
                    }
                }
                if candidate.expired == true { Text("This Actions build has expired.").font(.caption).foregroundStyle(.secondary) }
                else if candidate.needsToken && !model.hasToken { Text(GitHubIPAFinder.tokenNote).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .sheet(isPresented: $tokenSheet) {
            NavigationStack { TokenSetupView(onDone: { tokenSheet = false; downloads.start(candidate) }) }.inAppBrowser()
        }
    }
}

struct BuildOptionCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var builds: BuildManager
    let option: BuildOption
    @State private var scheme = ""
    @State private var showAdvanced = false

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                AppIconView(url: nil, systemName: "hammer.fill", size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(option.displayName).font(.headline)
                    Text(option.repoURL.absoluteString.replacingOccurrences(of: "https://", with: "")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    HStack(spacing: 6) {
                        Pill(text: option.projectType?.displayName ?? "Auto-detect", color: option.projectType?.experimental == true ? .orange : Theme.green)
                        if let s = option.stars { Text("★ \(s)").font(.caption2).foregroundStyle(.secondary) }
                    }
                    if let p = option.projectPath { Text(p).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1) }
                }
            }
            if let n = option.note, !n.isEmpty { Text(n).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
            DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                TextField("Xcode scheme (optional)", text: $scheme)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(10).background(Theme.background, in: RoundedRectangle(cornerRadius: 10))
                Text("Leave empty – the factory picks the app's scheme automatically. Set it only if a build fails because the repo has several apps.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .font(.caption.weight(.semibold))
            BuildActionView(option: option, scheme: scheme)
        }
    }
}

/// The "Build IPA" button with its token check, errors and caption. Used by the link results and the AI results.
struct BuildActionView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var builds: BuildManager
    let option: BuildOption
    var scheme: String = ""
    @State private var starting = false
    @State private var error: String?
    @State private var needToken = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                guard model.hasToken else { needToken = true; return }
                starting = true; error = nil
                Task {
                    do {
                        _ = try await builds.start(option, title: option.displayName, scheme: scheme)
                        model.tab = .builds
                    } catch { self.error = error.localizedDescription }
                    starting = false
                }
            } label: {
                HStack {
                    if starting { ProgressView().tint(.white) }
                    Label("Build IPA", systemImage: "hammer.fill")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(starting)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            Text("Free: runs on a Mac in your own GitHub (ipa-factory). Takes about 5–25 minutes; keep IPA Finder open to follow it.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $needToken) {
            NavigationStack { TokenSetupView(onDone: { needToken = false }) }.inAppBrowser()
        }
    }
}

struct RelatedRow: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openURL) private var openURL
    let link: RelatedLink
    var body: some View {
        Button {
            if link.kind == .repo { model.ask(link.url.absoluteString) } else { openURL(link.url) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: link.kind == .appStore ? "applelogo" : link.kind == .repo ? "chevron.left.forwardslash.chevron.right" : "globe")
                    .foregroundStyle(Theme.green).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                    if let s = link.subtitle { Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading) }
                }
                Spacer()
                Image(systemName: link.kind == .repo ? "magnifyingglass" : "arrow.up.right").font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }
}
