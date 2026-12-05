import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var model: AppModel
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if history.items.isEmpty { Text("Nothing yet.").foregroundStyle(.secondary) }
                    ForEach(history.items) { item in
                        Button { model.ask(item.input) } label: { HistoryRow(item: item) }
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
            .confirmationDialog("Clear history?", isPresented: $confirmClear) {
                Button("Clear history", role: .destructive) { history.clear() }
            }
        }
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
