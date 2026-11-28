import UIKit
import SwiftUI
import UniformTypeIdentifiers

/// Share-sheet extension: takes the shared link (Safari, App Store, Play Store web, GitHub…) and opens
/// IPA Finder with ipafinder://open?url=… . No App Group needed (free Apple IDs strip them).
final class ShareViewController: UIViewController {
    private let state = ShareState()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let host = UIHostingController(rootView: ShareCard(state: state, close: { [weak self] in self?.done() }))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)

        Task { @MainActor in
            guard let text = await extractLink() else {
                state.message = "No link found in what you shared."
                return
            }
            state.link = text
            var c = URLComponents()
            c.scheme = "ipafinder"; c.host = "open"
            c.queryItems = [URLQueryItem(name: "url", value: text)]
            guard let url = c.url else { return }
            // Also put it on the clipboard as a fallback ("Paste" in the app).
            UIPasteboard.general.string = text
            if openMainApp(url) {
                state.message = "Opening IPA Finder…"
                try? await Task.sleep(nanoseconds: 700_000_000)
                done()
            } else {
                state.message = "Copied! Open IPA Finder and tap Paste."
            }
        }
    }

    private func done() { extensionContext?.completeRequest(returningItems: nil) }

    private func extractLink() async -> String? {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        var texts: [String] = []
        for item in items {
            for p in item.attachments ?? [] {
                if p.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let v = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) {
                    if let u = v as? URL, u.scheme?.hasPrefix("http") == true { return u.absoluteString }
                    if let s = v as? String { texts.append(s) }
                    if let d = v as? Data, let s = String(data: d, encoding: .utf8) { texts.append(s) }
                }
                if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let v = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) {
                    if let s = v as? String { texts.append(s) }
                    if let u = v as? URL { texts.append(u.absoluteString) }
                }
            }
            if let s = item.attributedContentText?.string { texts.append(s) }
        }
        for t in texts { if let u = LinkClassifier.firstURL(in: t) { return u.absoluteString } }
        // plain app name shared as text
        return texts.first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : String($0.prefix(200)) }
    }

    /// Extensions can't use UIApplication.shared; walk the responder chain to the host UIApplication and call
    /// -openURL:options:completionHandler: dynamically (works on iOS 16–18+).
    private func openMainApp(_ url: URL) -> Bool {
        var responder: UIResponder? = self
        let openSel = sel_registerName("openURL:options:completionHandler:")
        while let r = responder {
            if r is UIApplication, r.responds(to: openSel), let imp = r.method(for: openSel) {
                typealias OpenFn = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
                let fn = unsafeBitCast(imp, to: OpenFn.self)
                fn(r, openSel, url as NSURL, NSDictionary(), nil)
                return true
            }
            responder = r.next
        }
        return false
    }
}

final class ShareState: ObservableObject {
    @Published var link: String?
    @Published var message = "Reading the link…"
}

struct ShareCard: View {
    @ObservedObject var state: ShareState
    var close: () -> Void
    var body: some View {
        VStack {
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: "shippingbox.fill").font(.system(size: 34, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(Color(red: 0x15 / 255, green: 0xC4 / 255, blue: 0x7E / 255), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                Text("IPA Finder").font(.headline)
                Text(state.message).font(.subheadline).multilineTextAlignment(.center)
                if let l = state.link { Text(l).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                Button("Done", action: close).font(.headline).padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: 360)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding()
            Spacer()
        }
    }
}
