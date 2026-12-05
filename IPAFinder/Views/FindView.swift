import SwiftUI

struct FindView: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    AskAICard(focused: $focused)
                    if let f = model.fetch {
                        FetchCard(fetch: f)
                        if let r = model.result { ResultView(result: r) }
                    } else if model.isResolving {
                        Card {
                            HStack(spacing: 12) {
                                ProgressView().tint(Theme.green)
                                Text(model.step).font(.subheadline).foregroundStyle(.secondary)
                                Spacer()
                                Button("Stop") { model.cancelResolve() }.font(.subheadline.weight(.semibold))
                            }
                        }
                    } else if let s = model.smart {
                        SmartResultsView(snapshot: s)
                    } else if let r = model.result {
                        ResultView(result: r)
                    } else {
                        examples
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("IPA Finder")
        }
    }

    var examples: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("TRY ASKING").font(.caption.weight(.bold)).foregroundStyle(.secondary).padding(.leading, 4)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(AskAICard.samples, id: \.self) { t in
                    Button { focused = false; model.ask(t) } label: {
                        Text(t).font(.footnote.weight(.semibold)).foregroundStyle(Theme.green)
                            .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity)
                            .background(Theme.green.opacity(0.12), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            Text("OR PASTE A LINK").font(.caption.weight(.bold)).foregroundStyle(.secondary).padding(.leading, 4)
            Card {
                ExampleRow(icon: "chevron.left.forwardslash.chevron.right", title: "Any GitHub link",
                           text: "Repo, release, .ipa file or Actions build: finds the IPA and downloads it right here. No IPA? It can build one from the source.", sample: "https://github.com/ish-app/ish")
                Divider()
                ExampleRow(icon: "applelogo", title: "App Store link",
                           text: "Finds the developer's own sideloadable IPA or an open-source version. (App Store apps themselves are encrypted.)", sample: "https://apps.apple.com/us/app/delta-game-emulator/id1048524688")
                Divider()
                ExampleRow(icon: "play.fill", title: "Google Play link",
                           text: "Checks if the app is open source and built with Flutter / React Native, so it can be built for iPhone.", sample: "https://play.google.com/store/apps/details?id=org.schabi.newpipe")
                Divider()
                ExampleRow(icon: "globe", title: "Website or AltStore source",
                           text: "Uses the IPA and GitHub links on the page.", sample: "https://getutm.app")
            }
            Text("Tip: in Safari, the App Store or Play Store tap Share → IPA Finder to send the link straight here.")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
        }
    }
}

struct ExampleRow: View {
    @EnvironmentObject var model: AppModel
    var icon: String, title: String, text: String, sample: String
    var body: some View {
        Button { model.ask(sample) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).font(.headline).foregroundStyle(Theme.green).frame(width: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(text).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    Text("Try: " + sample).font(.caption2).foregroundStyle(Theme.green).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
    }
}
