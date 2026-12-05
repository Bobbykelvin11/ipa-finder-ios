import SafariServices
import SwiftUI

/// Shows web pages in a browser sheet inside IPA Finder instead of switching to Safari. Downloads never go
/// through it – files are always downloaded by the app itself.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let c = SFSafariViewController(url: url)
        c.preferredControlTintColor = UIColor(Theme.green)
        c.dismissButtonStyle = .close
        return c
    }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

struct BrowserPage: Identifiable { let id = UUID(); let url: URL }

/// Routes every openURL / Link in the subtree to the in-app browser. Non-web links (other apps) are ignored.
struct InAppBrowserModifier: ViewModifier {
    @State private var page: BrowserPage?
    func body(content: Content) -> some View {
        content
            .environment(\.openURL, OpenURLAction { url in
                guard let s = url.scheme?.lowercased(), s == "https" || s == "http" else { return .discarded }
                page = BrowserPage(url: url)
                return .handled
            })
            .sheet(item: $page) { p in SafariView(url: p.url).ignoresSafeArea() }
    }
}

extension View {
    /// Opens links in a sheet inside the app. Apply at the root and inside each sheet.
    func inAppBrowser() -> some View { modifier(InAppBrowserModifier()) }
}
