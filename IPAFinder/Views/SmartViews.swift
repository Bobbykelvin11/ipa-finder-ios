import SwiftUI

/// The big "Ask AI: what app do you need?" box at the top of the Find tab.
/// Type a need or paste a link, press Return – it searches by itself.
struct AskAICard: View {
    @EnvironmentObject var model: AppModel
    var focused: FocusState<Bool>.Binding
    @State private var lastCount = 0

    static let samples = ["free video editor", "Spotify-like music app", "ad-free YouTube player", "retro game emulator", "offline PDF reader"]

    var engineName: String { model.hasGroqKey ? "Groq" : AIEngines.activeName }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.title2.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 46, height: 46).background(Theme.gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask AI: what app do you need?").font(.headline)
                    Text("Describe it in your own words – or paste any app link. Smart search: \(engineName).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            TextField("e.g. free video editor · Spotify-like music app · or paste a link", text: $model.input, axis: .vertical)
                .lineLimit(1...4)
                .font(.title3)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused(focused)
                .onSubmit { focused.wrappedValue = false; model.ask() }
                .onChange(of: model.input) { v in
                    // Return key in a multi-line field adds a newline: treat it as "search"
                    if v.contains("\n") {
                        model.input = v.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                        focused.wrappedValue = false
                        model.ask()
                    } else if v.count - lastCount > 12, let k = LinkClassifier.classify(text: v), !isSearch(k) {
                        // a link was pasted into the box: go straight to it
                        focused.wrappedValue = false
                        model.ask()
                    }
                    lastCount = v.count
                }
                .padding(14)
                .background(Theme.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.green.opacity(focused.wrappedValue ? 0.9 : 0.35), lineWidth: 2))
                .overlay(alignment: .topTrailing) {
                    if !model.input.isEmpty {
                        Button { model.clearSearch() } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.padding(10)
                    }
                }
            HStack(spacing: 10) {
                PasteButton(payloadType: String.self) { strings in
                    guard let s = strings.first else { return }
                    Task { @MainActor in
                        model.input = s.trimmingCharacters(in: .whitespacesAndNewlines)
                        model.ask()
                    }
                }
                .tint(Theme.green)
                .labelStyle(.titleAndIcon)
                .buttonBorderShape(.capsule)
                Button {
                    focused.wrappedValue = false
                    model.ask()
                } label: {
                    Label("Find my app", systemImage: "sparkle.magnifyingglass").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.input.trimmingCharacters(in: .whitespaces).isEmpty || model.isResolving || model.isAsking)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.green.opacity(0.45), lineWidth: 1.5))
        .shadow(color: Theme.green.opacity(0.18), radius: 10, y: 3)
    }

    func isSearch(_ k: LinkKind) -> Bool { if case .search = k { return true }; return false }
}

/// Live progress + ranked answers for a plain-language search.
struct SmartResultsView: View {
    @EnvironmentObject var model: AppModel
    let snapshot: SmartSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !snapshot.refused { SmartProgressCard(snapshot: snapshot) }

            if !snapshot.notes.isEmpty {
                Card {
                    ForEach(snapshot.notes, id: \.self) { n in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: snapshot.refused ? "hand.raised.fill" : "info.circle.fill").foregroundStyle(.orange)
                            Text(n).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            ForEach([HitTier.readyIPA, .buildable, .officialStore], id: \.self) { tier in
                let hits = snapshot.hits(in: tier)
                if !hits.isEmpty {
                    SectionTitle(title(tier), count: hits.count)
                    ForEach(hits) { h in SmartHitCard(hit: h) }
                }
            }

            if snapshot.finished && snapshot.hits.isEmpty && !snapshot.refused {
                Card {
                    Label("Nothing matched yet", systemImage: "questionmark.circle").font(.headline)
                    Text("Try different words (\"pdf reader\" instead of \"document app\"), name an app you know, or paste a link to it. Lots of searches in a row can hit GitHub's free limit – adding your GitHub token in Settings fixes that.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    func title(_ t: HitTier) -> String {
        switch t {
        case .readyIPA: return "Ready to download"
        case .buildable: return "Can be built for you"
        case .officialStore: return "Official App Store apps"
        }
    }
}

struct SmartProgressCard: View {
    @EnvironmentObject var model: AppModel
    let snapshot: SmartSnapshot

    var body: some View {
        Card {
            HStack(spacing: 10) {
                if snapshot.finished {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green)
                } else {
                    ProgressView().tint(Theme.green)
                }
                Text(snapshot.progressLine).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if !snapshot.finished {
                    Button("Stop") { model.cancelAsk() }.font(.subheadline.weight(.semibold))
                }
            }
            if let p = snapshot.plan {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Understood as: \(p.intent.isEmpty ? snapshot.query : p.intent)").font(.caption).foregroundStyle(.secondary)
                    Text("Searches: " + p.queries.prefix(4).joined(separator: " · ") + (p.apps.isEmpty ? "" : "  |  Apps: " + p.apps.prefix(4).joined(separator: ", ")))
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(3)
                    Text("AI: \(p.engine)").font(.caption2.weight(.semibold)).foregroundStyle(Theme.green)
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(SearchLane.allCases, id: \.self) { lane in
                    LaneChip(lane: lane, state: snapshot.lanes[lane] ?? LaneState())
                }
            }
        }
    }
}

struct LaneChip: View {
    let lane: SearchLane
    let state: LaneState

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: lane.icon).font(.caption).foregroundStyle(Theme.green).frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(lane.title).font(.caption.weight(.semibold)).lineLimit(1)
                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            switch state.status {
            case .waiting, .running: ProgressView().controlSize(.small).tint(Theme.green)
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green)
            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    var detail: String {
        switch state.status {
        case .waiting: return "waiting…"
        case .running: return state.found > 0 ? "found \(state.found)…" : "searching…"
        case .done: return state.found == 0 ? "nothing" : "found \(state.found)"
        case .failed(let why): return why
        }
    }
}

struct SmartHitCard: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openURL) private var openURL
    let hit: SmartHit

    var tierColor: Color { hit.tier == .readyIPA ? Theme.green : hit.tier == .buildable ? .blue : .gray }

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                AppIconView(url: hit.iconURL, systemName: hit.tier == .buildable ? "hammer.fill" : hit.tier == .officialStore ? "applelogo" : "shippingbox.fill", size: 50)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(hit.title).font(.headline).lineLimit(1)
                        Pill(text: hit.tier.label, color: tierColor)
                    }
                    Text(hit.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).lineLimit(4)
                    stats
                    Text(hit.sourceLabel).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            switch hit.tier {
            case .readyIPA:
                if let c = hit.candidate { CandidateActions(candidate: c) }
            case .buildable:
                if let b = hit.build { BuildActionView(option: b) }
            case .officialStore:
                if let u = hit.storeURL {
                    Button { openURL(u) } label: { Label("View App Store page", systemImage: "doc.text.magnifyingglass") }
                        .buttonStyle(SecondaryButtonStyle())
                }
            }
            if hit.tier != .officialStore, let repo = hit.repoURL {
                Button { model.ask(repo.absoluteString) } label: {
                    Label("Full details for this project", systemImage: "doc.text.magnifyingglass").font(.caption.weight(.semibold))
                }
            }
        }
    }

    var stats: some View {
        HStack(spacing: 10) {
            if let s = hit.stars { Label(Self.compact(s), systemImage: "star.fill").foregroundStyle(.orange) }
            if let u = hit.updated { Label(u, systemImage: "clock") }
            if let z = hit.sizeBytes, z > 0 { Label(z.fileSize, systemImage: "arrow.down.circle") }
        }
        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
    }

    static func compact(_ n: Int) -> String {
        n >= 10_000 ? "\(n / 1000)k" : n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)"
    }
}
