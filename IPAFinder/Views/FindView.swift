import SwiftUI

struct FindView: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    inputCard
                    if model.isResolving {
                        Card {
                            HStack(spacing: 12) {
                                ProgressView().tint(Theme.green)
                                Text(model.step).font(.subheadline).foregroundStyle(.secondary)
                                Spacer()
                                Button("Stop") { model.cancelResolve() }.font(.subheadline.weight(.semibold))
                            }
                        }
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

    var inputCard: some View {
        Card(padding: 16) {
            HStack(spacing: 10) {
                AppIconView(url: nil, systemName: "shippingbox.fill", size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Paste any app link").font(.headline)
                    Text("GitHub, App Store, Google Play, a website, an AltStore source – or just type the app's name.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            TextField("https://github.com/… or app name", text: $model.input, axis: .vertical)
                .lineLimit(1...4)
                .font(.title3)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.search)
                .focused($focused)
                .onSubmit { model.resolve() }
                .padding(14)
                .background(Theme.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.green.opacity(focused ? 0.8 : 0.25), lineWidth: 1.5))
                .overlay(alignment: .topTrailing) {
                    if !model.input.isEmpty {
                        Button { model.input = ""; model.result = nil } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.padding(10)
                    }
                }
            HStack(spacing: 10) {
                PasteButton(payloadType: String.self) { strings in
                    guard let s = strings.first else { return }
                    Task { @MainActor in
                        model.input = s.trimmingCharacters(in: .whitespacesAndNewlines)
                        model.resolve()
                    }
                }
                .tint(Theme.green)
                .labelStyle(.titleAndIcon)
                .buttonBorderShape(.capsule)
                Button {
                    focused = false
                    model.resolve()
                } label: {
                    Label("Find IPA", systemImage: "magnifyingglass").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.input.trimmingCharacters(in: .whitespaces).isEmpty || model.isResolving)
            }
        }
    }

    var examples: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("WHAT YOU CAN PASTE").font(.caption.weight(.bold)).foregroundStyle(.secondary).padding(.leading, 4)
            Card {
                ExampleRow(icon: "chevron.left.forwardslash.chevron.right", title: "GitHub repo or release",
                           text: "Gets the IPA from Releases, or builds one from the iOS source code.", sample: "https://github.com/ish-app/ish")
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
        Button { model.resolve(sample) } label: {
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
