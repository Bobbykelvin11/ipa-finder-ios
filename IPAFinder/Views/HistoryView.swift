import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var model: AppModel
    @State private var share: ShareItem?
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if downloads.files.isEmpty {
                        Text("Downloaded IPAs appear here and in the Files app → On My iPhone → IPA Finder → IPAs.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(downloads.files, id: \.self) { f in
                        Button { share = ShareItem(url: f) } label: {
                            HStack {
                                Image(systemName: "shippingbox.fill").foregroundStyle(Theme.green)
                                VStack(alignment: .leading) {
                                    Text(f.lastPathComponent).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                                    Text(size(f)).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "square.and.arrow.up").foregroundStyle(Theme.green)
                            }
                        }
                    }
                    .onDelete { idx in idx.map { downloads.files[$0] }.forEach(downloads.delete) }
                } header: { Text("Downloaded IPAs") }

                Section {
                    if history.items.isEmpty { Text("Nothing yet.").foregroundStyle(.secondary) }
                    ForEach(history.items) { item in
                        Button { model.resolve(item.input) } label: { HistoryRow(item: item) }
                    }
                    .onDelete { history.remove(at: $0) }
                } header: {
                    HStack {
                        Text("Found & built")
                        Spacer()
                        if !history.items.isEmpty { Button("Clear") { confirmClear = true }.font(.caption) }
                    }
                }
            }
            .navigationTitle("History")
            .sheet(item: $share) { ActivityView(items: [$0.url]) }
            .confirmationDialog("Clear history?", isPresented: $confirmClear) {
                Button("Clear history", role: .destructive) { history.clear() }
            }
            .onAppear { downloads.refresh() }
        }
    }

    func size(_ u: URL) -> String {
        let s = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return Int64(s).fileSize
    }
}

struct HistoryRow: View {
    let item: HistoryItem
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                Text(item.detail ?? item.candidate?.fileName ?? item.input).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(item.date, style: .date).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
    var icon: String {
        switch item.kind {
        case .found: return "magnifyingglass"
        case .built: return "hammer.fill"
        case .downloaded: return "arrow.down.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }
    var color: Color { item.kind == .failed ? .red : Theme.green }
}
