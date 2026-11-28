import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var newSource = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { TokenSetupView() } label: {
                        HStack {
                            Image(systemName: model.hasToken ? "checkmark.seal.fill" : "key.fill")
                                .foregroundStyle(model.hasToken ? Theme.green : .orange)
                            VStack(alignment: .leading) {
                                Text("GitHub token").font(.body.weight(.semibold))
                                Text(model.hasToken ? "Saved in the Keychain – builds are on" : "Needed once to build IPAs (free)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Building IPAs") } footer: {
                    Text("Builds run in your own free GitHub repo \(model.factory.owner)/\(model.factory.repo). The token also raises GitHub's search limit from 60 to 5,000 lookups an hour.")
                }

                Section {
                    let apple = AIEngines.appleStatus()
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: apple.ok ? "checkmark.seal.fill" : "circle.dashed").foregroundStyle(apple.ok ? Theme.green : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Apple on-device AI").font(.body.weight(.semibold))
                            Text(apple.text).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Built-in keywords").font(.body.weight(.semibold))
                            Text("Always on, works offline: removes filler words, adds synonyms and understands \"like <app>\".")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    NavigationLink { GroqKeyView() } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: model.hasGroqKey ? "checkmark.seal.fill" : "key.horizontal").foregroundStyle(model.hasGroqKey ? Theme.green : .orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Groq key (optional)").font(.body.weight(.semibold))
                                Text(model.hasGroqKey ? "Saved – smarter queries are on" : "Free key for smarter queries")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Ask AI search") } footer: {
                    Text("The Find tab's Ask AI box uses Groq if you add a key, otherwise Apple's on-device model, otherwise the built-in keywords. None of it costs anything.")
                }

                Section("Factory repo") {
                    LabeledContent("Owner") {
                        TextField("owner", text: $model.factory.owner).multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    LabeledContent("Repo") {
                        TextField("repo", text: $model.factory.repo).multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Link(destination: model.factory.repoURL) { Label("Open ipa-factory on GitHub", systemImage: "safari") }
                    Button("Reset to Bobbykelvin11/ipa-factory") { model.factory = FactoryConfig() }
                }

                Section {
                    ForEach(model.sources) { s in
                        VStack(alignment: .leading) {
                            Text(s.name).font(.subheadline.weight(.semibold))
                            Text(s.url.absoluteString).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .onDelete { model.sources.remove(atOffsets: $0) }
                    HStack {
                        TextField("Add source URL (https://…)", text: $newSource)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        Button("Add") { addSource() }.disabled(URL(string: newSource)?.host == nil)
                    }
                    Button("Restore the default list") { model.sources = AltSources.defaults }
                } header: { Text("AltStore / SideStore sources") } footer: {
                    Text("IPA Finder searches these sources by app name. Sources that share cracked or tweaked apps are refused.")
                }

                Section("Good to know") {
                    InfoRow(icon: "lock.fill", text: "App Store apps are encrypted (FairPlay) and can't be converted. IPA Finder finds the developer's own IPA or an open-source version instead.")
                    InfoRow(icon: "play.slash.fill", text: "Android apps can't become iPhone apps. Only open-source Flutter or React Native apps can be built for iPhone.")
                    InfoRow(icon: "signature", text: "IPAs are unsigned. AltStore, SideStore or Sideloadly sign them with your Apple ID. Free Apple IDs: 3 apps, re-sign every 7 days.")
                    InfoRow(icon: "hand.raised.fill", text: "No cracked, decrypted or modded apps – those sites are blocked.")
                }

                Section {
                    LabeledContent("Version", value: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0")
                    Link(destination: URL(string: "https://github.com/Bobbykelvin11/ipa-finder-ios")!) { Label("Source code", systemImage: "chevron.left.forwardslash.chevron.right") }
                } footer: { Text("IPA Finder · Bobby Media Co") }
            }
            .navigationTitle("Settings")
        }
    }

    func addSource() {
        guard let u = URL(string: newSource.trimmingCharacters(in: .whitespaces)), u.host != nil else { return }
        if Blocklist.isBlocked(url: u) { newSource = "That source shares cracked apps – not allowed"; return }
        model.sources.append(AltSourceRef(name: u.host ?? "Source", url: u))
        newSource = ""
    }
}

/// Optional free Groq key: steps, save, test, remove.
struct GroqKeyView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openURL) private var openURL
    @State private var key = ""
    @State private var checking = false
    @State private var status: (ok: Bool, text: String)?

    var body: some View {
        Form {
            Section {
                Step(n: 1, text: "Tap the button, then sign in to Groq with Google or email. The free plan needs no credit card.")
                Button { openURL(URL(string: "https://console.groq.com/keys")!) } label: { Label("Open console.groq.com/keys", systemImage: "safari") }
                    .buttonStyle(PrimaryButtonStyle()).listRowSeparator(.hidden)
                Step(n: 2, text: "Tap Create API Key, name it \"IPA Finder\" and copy the key (it starts with gsk_).")
                Step(n: 3, text: "Paste it below and tap Save & test.")
            } header: { Text("Get a free key") }
            Section {
                SecureField("gsk_…", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button {
                    model.saveGroqKey(key); key = ""
                    checking = true; status = nil
                    Task {
                        switch await model.testGroqKey() {
                        case .success: status = (true, "Works – Ask AI will use Groq first.")
                        case .failure(let e): status = (false, e.localizedDescription)
                        }
                        checking = false
                    }
                } label: {
                    HStack { if checking { ProgressView() }; Text("Save & test") }
                }
                .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || checking)
                if model.hasGroqKey {
                    Button("Test saved key") {
                        checking = true; status = nil
                        Task {
                            switch await model.testGroqKey() {
                            case .success: status = (true, "Works – Ask AI will use Groq first.")
                            case .failure(let e): status = (false, e.localizedDescription)
                            }
                            checking = false
                        }
                    }.disabled(checking)
                    Button("Remove key", role: .destructive) { model.deleteGroqKey(); status = nil }
                }
                if let status {
                    Label(status.text, systemImage: status.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(status.ok ? Theme.green : .orange).font(.footnote)
                }
            } header: { Text("Your key") } footer: {
                Text("Stored only in this iPhone's Keychain. When it's on, the words you type in Ask AI (never your files or token) are sent to Groq to turn them into search terms. Remove the key to stop that.")
            }
        }
        .navigationTitle("Groq key")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct InfoRow: View {
    var icon: String, text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(Theme.green).frame(width: 22)
            Text(text).font(.footnote)
        }
    }
}

/// One-time token setup with step-by-step instructions for Safari on iPhone.
struct TokenSetupView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openURL) private var openURL
    var onDone: (() -> Void)?
    @State private var token = ""
    @State private var checking = false
    @State private var status: (ok: Bool, text: String)?

    var createURL: URL {
        var c = URLComponents(string: "https://github.com/settings/personal-access-tokens/new")!
        c.queryItems = [
            .init(name: "name", value: "IPA Finder"),
            .init(name: "description", value: "Lets the IPA Finder app start builds in ipa-factory"),
            .init(name: "target_name", value: model.factory.owner),
            .init(name: "expires_in", value: "366"),
            .init(name: "actions", value: "write"),
            .init(name: "contents", value: "write"),
        ]
        return c.url!
    }

    var body: some View {
        Form {
            Section {
                Step(n: 1, text: "Tap the button below. Safari opens GitHub's \"New fine-grained token\" page (sign in as \(model.factory.owner) if asked). Name, expiry and permissions are filled in for you.")
                Button { openURL(createURL) } label: { Label("Open GitHub token page", systemImage: "safari") }
                    .buttonStyle(PrimaryButtonStyle()).listRowSeparator(.hidden)
                Step(n: 2, text: "Check Resource owner is \(model.factory.owner) and Expiration is 366 days (or pick your own).")
                Step(n: 3, text: "Under Repository access choose \"Only select repositories\", then pick \(model.factory.repo).")
                Step(n: 4, text: "Under Permissions → Repository permissions, make sure Actions = Read and write and Contents = Read and write. (Metadata = Read-only is added automatically.)")
                Step(n: 5, text: "Scroll down, tap Generate token, confirm, then tap the copy icon next to the token (it starts with github_pat_). GitHub shows it only once.")
                Step(n: 6, text: "Come back here, paste it below and tap Save & check.")
            } header: { Text("Create your token (2 minutes, free)") } footer: {
                Text("If the page looks cramped, tap aA in Safari's address bar → Request Desktop Website.")
            }

            Section("Your token") {
                SecureField(model.hasToken ? "Saved – paste a new one to replace it" : "github_pat_…", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                PasteButton(payloadType: String.self) { s in
                    Task { @MainActor in token = s.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
                }
                Button {
                    Task { await saveAndCheck() }
                } label: {
                    HStack {
                        if checking { ProgressView() }
                        Text(token.isEmpty && model.hasToken ? "Check saved token" : "Save & check")
                    }
                }
                .disabled(checking || (token.isEmpty && !model.hasToken))
                if let status {
                    Label(status.text, systemImage: status.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(status.ok ? Theme.green : .red).font(.footnote)
                }
                if model.hasToken {
                    Button("Delete saved token", role: .destructive) { model.deleteToken(); status = nil }
                }
            }

            Section {
                Text("The token is kept only in this iPhone's Keychain and is sent only to api.github.com. It can only touch your \(model.factory.repo) repo. You can revoke it any time at github.com → Settings → Developer settings → Fine-grained tokens.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("GitHub token")
        .toolbar { if let onDone { ToolbarItem(placement: .cancellationAction) { Button("Close") { onDone() } } } }
    }

    func saveAndCheck() async {
        checking = true
        defer { checking = false }
        if !token.isEmpty {
            guard token.hasPrefix("github_pat_") || token.hasPrefix("ghp_") else {
                status = (false, "That doesn't look like a GitHub token (they start with github_pat_)."); return
            }
            guard model.saveToken(token) else { status = (false, "Couldn't save to the Keychain."); return }
            token = ""
        }
        switch await model.verifyToken() {
        case .success(let login):
            status = (true, "Working! Signed in as \(login). You can build IPAs now.")
            if let onDone { try? await Task.sleep(nanoseconds: 1_200_000_000); onDone() }
        case .failure(let e):
            status = (false, e.localizedDescription)
        }
    }
}

struct Step: View {
    var n: Int, text: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(Theme.green, in: Circle())
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
}
