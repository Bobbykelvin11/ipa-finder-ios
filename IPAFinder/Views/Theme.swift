import SwiftUI
import UIKit

enum Theme {
    static let green = Color(red: 0x15 / 255, green: 0xC4 / 255, blue: 0x7E / 255)
    static let greenDark = Color(red: 0x0E / 255, green: 0x9A / 255, blue: 0x62 / 255)
    static let gradient = LinearGradient(colors: [green, greenDark], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let card = Color(UIColor.secondarySystemGroupedBackground)
    static let background = Color(UIColor.systemGroupedBackground)
    static let orange = Color.orange
}

struct Card<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.green
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity)
            .background(color.opacity(configuration.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.green)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .background(Theme.green.opacity(configuration.isPressed ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct Pill: View {
    var text: String
    var color: Color = Theme.green
    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}

struct AppIconView: View {
    var url: URL?
    var systemName = "app.dashed"
    var size: CGFloat = 52
    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { img in img.resizable().scaledToFill() } placeholder: { placeholder }
            } else { placeholder }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
    }
    var placeholder: some View {
        ZStack {
            Theme.gradient
            Image(systemName: systemName).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white)
        }
    }
}

/// UIActivityViewController for sharing a downloaded IPA (AirDrop, Files, AltStore, SideStore…).
struct ActivityView: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// "Save to Files" picker.
struct ExportPicker: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
}

struct ShareItem: Identifiable { let id = UUID(); let url: URL }
